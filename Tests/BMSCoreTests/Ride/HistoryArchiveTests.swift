import Foundation
import Testing

@testable import BMSCore

struct HistoryArchiveTests {
  let base: Int64 = 1_700_000_000_000

  @Test func liveCheckpointsAndFinalStopProduceOneHistoryRow() {
    var archive = HistoryArchive()
    for second in 1...30 {
      archive.saveRide(RideRecord(startTime: base, endTime: base + Int64(second) * 1_000,
                                 distanceKm: Double(second) / 100))
    }
    #expect(archive.rides.count == 1)
    #expect(archive.rides.first?.endTime == base + 30_000)
    archive.saveRide(RideRecord(startTime: base + 60_000, endTime: base + 61_000))
    #expect(archive.rides.count == 2)
    #expect(archive.rides.first?.startTime == base + 60_000)
    for second in 1...110 {
      let start = base + Int64(second) * 100_000
      archive.saveRide(RideRecord(startTime: start, endTime: start + 1_000))
    }
    #expect(archive.rides.count == 100)
    #expect(archive.rides.first?.startTime == base + 11_000_000)
  }

  @Test func exportImportsAndroidShapeAndDeduplicates() throws {
    let point = TrackPoint(
      latitude: 39.908823, longitude: 116.397470, timestamp: base, speedKmh: 30, accuracyM: 4)
    let ride = RideRecord(
      startTime: base, endTime: base + 60_000, distanceKm: 1.2,
      maxSpeedKmh: 41, averageSpeedKmh: 20, consumedWh: 12,
      track: [point],
      telemetry: [RideTelemetryPoint(timestamp: base, speedKmh: 30, voltageV: 60, currentA: 4)])
    let speed = SpeedRecord(
      id: "trip-1", name: "Bike", startTime: base, endTime: base + 60_000,
      maxSpeedKmh: 40, averageSpeedKmh: 22, distanceKm: 0.4, energyWh: 9, accuracyM: 3,
      altitudeM: 88)
    var source = HistoryArchive(rides: [ride], speeds: [speed])
    let json = try #require(
      String(
        data: source.export(
          category: .all,
          at: Date(timeIntervalSince1970: Double(base + 60_000) / 1000),
          timeZone: TimeZone(secondsFromGMT: 0)!, locale: Locale(identifier: "en_US")),
        encoding: .utf8))
    #expect(json.contains("bms-hud-history-backup"))
    #expect(json.contains("\"rides\""))
    #expect(json.contains("\"speeds\""))
    #expect(!json.contains("startTime\": \(base)"))
    let importedRide = try #require(source.rides.first)
    #expect(abs(importedRide.track[0].latitude - point.latitude) < 1e-7)
    #expect(abs(importedRide.track[0].longitude - point.longitude) < 1e-7)
    #expect(importedRide.telemetry == ride.telemetry)
    let result = try source.merge(Data(json.utf8))
    #expect(result == ImportResult(ridesAdded: 0, speedsAdded: 0))

    var legacy: [String: Any] = [
      "startTime": base, "endTime": base + 60_000, "distanceKm": 1.0,
      "track": [[39.9102264981, 116.4037135824, base, 30, NSNull()]], "telemetry": NSNull(),
    ]
    legacy["telemetry"] = [[base, 30, 60, 2]]
    let packet: [String: Any] = [
      "format": "bms-hud-history-backup", "version": 1, "category": "ride", "records": [legacy],
    ]
    let old = try JSONSerialization.data(withJSONObject: packet)
    var empty = HistoryArchive()
    #expect(try empty.merge(old, category: .ride).ridesAdded == 1)
    #expect(abs(empty.rides[0].track[0].latitude - point.latitude) < 1e-7)
  }

  @Test func speedTextFieldsAndMissingBmsMetricsImport() throws {
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.timeZone = TimeZone(secondsFromGMT: 0)
    date.dateFormat = "yyyy-MM-dd HH:mm"
    let packet: [String: Any] = [
      "format": "bms-hud-history-backup", "version": 1, "category": "speed",
      "records": [
        [
          "id": "1685580000000", "name": "测试", "dateText": "2023-06-01 12:00",
          "elapsedText": "01:02:03", "maxSpeedText": "70.4", "avgSpeedText": "42.5",
          "distanceKmText": "43.21", "energyWhText": "0.00", "gpsAccuracyText": "±5",
          "altitudeText": "120",
        ]
      ],
    ]
    var archive = HistoryArchive(rides: [RideRecord(startTime: base, endTime: base + 1_000)])
    let data = try JSONSerialization.data(withJSONObject: packet)
    #expect(try archive.merge(data, category: .speed).speedsAdded == 1)
    let record = try #require(archive.speeds.first)
    #expect(record.elapsedMs == 3_723_000)
    #expect(record.maxSpeedKmh == 70.4 && record.averageSpeedKmh == 42.5)
    #expect(record.distanceKm == 43.21 && record.accuracyM == 5 && record.altitudeM == 120)

    let noBms = RideRecord(
      startTime: base, endTime: base + 1_000,
      telemetry: [RideTelemetryPoint(timestamp: base, speedKmh: 3)])
    let encoded = try #require(String(data: archive.export(category: .ride), encoding: .utf8))
    #expect(encoded.contains("iosUnavailableMetrics"))
    #expect(noBms.telemetry[0].voltageV == nil)
  }

  @Test func rejectsInvalidFutureAndWrongCategoryBackups() throws {
    var archive = HistoryArchive()
    #expect(throws: HistoryBackupError.wrongFormat) {
      try archive.merge(Data("{}".utf8))
    }
    let future: [String: Any] = [
      "format": "bms-hud-history-backup", "version": 99, "category": "ride", "records": [],
    ]
    #expect(throws: HistoryBackupError.unsupportedVersion) {
      try archive.merge(JSONSerialization.data(withJSONObject: future))
    }
    let wrong: [String: Any] = [
      "format": "bms-hud-history-backup", "version": 1, "category": "speed", "records": [],
    ]
    #expect(throws: HistoryBackupError.categoryMismatch) {
      try archive.merge(JSONSerialization.data(withJSONObject: wrong), category: .ride)
    }
    #expect(throws: HistoryBackupError.invalidJSON) { try archive.merge(Data([0, 0, 0])) }
  }

  @Test func standaloneRideAndSpeedRoundTripWithoutInventingElectricalValues() throws {
    let ride = RideRecord(startTime: base, endTime: base + 10_000,
                          telemetry: [RideTelemetryPoint(timestamp: base + 1_000, speedKmh: 24)])
    let speed = SpeedRecord(id: "standalone", startTime: base, endTime: base + 10_001)
    let source = HistoryArchive(rides: [ride], speeds: [speed])
    let data = try source.export()
    var restored = HistoryArchive()
    let imported = try restored.merge(data)
    #expect(imported == ImportResult(ridesAdded: 1, speedsAdded: 1))
    #expect(restored.rides.first?.telemetry == ride.telemetry)
    #expect(restored.rides.first?.consumedWh == nil)
    #expect(restored.rides.first?.maxPowerW == nil)
    #expect(restored.speeds.first?.energyWh == nil)
    #expect(restored.speeds.first?.accuracyM == nil)
    #expect(restored.speeds.first?.altitudeM == nil)
    #expect(restored.speeds.first?.startTime == base)
    #expect(restored.speeds.first?.endTime == base + 10_001)
  }
}
