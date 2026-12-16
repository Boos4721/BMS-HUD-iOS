import Foundation

public enum BackupCategory: String, Codable, Sendable { case ride, speed, all }
public struct ImportResult: Sendable, Equatable {
  public let ridesAdded: Int
  public let speedsAdded: Int
  public init(ridesAdded: Int, speedsAdded: Int) {
    self.ridesAdded = ridesAdded
    self.speedsAdded = speedsAdded
  }
}
public enum HistoryBackupError: Error, Equatable, LocalizedError {
  case invalidJSON, wrongFormat, unsupportedVersion, categoryMismatch
  public var errorDescription: String? {
    switch self {
    case .invalidJSON: "备份文件不是有效的 JSON。"
    case .wrongFormat: "请选择 BMS-HUD 历史记录备份。"
    case .unsupportedVersion: "此备份来自更新版本，请先更新应用。"
    case .categoryMismatch: "备份记录类型与导入选项不一致。"
    }
  }
}

/// Codable storage payload and Android-compatible V1 interchange.
public struct HistoryArchive: Codable, Sendable {
  public var rides: [RideRecord]
  public var speeds: [SpeedRecord]
  public init(rides: [RideRecord] = [], speeds: [SpeedRecord] = []) {
    self.rides = rides
    self.speeds = speeds
  }

  /// A live recording's end time changes at every tick. Replace its checkpoints
  /// by start time so periodic saves and the final stop remain one history row.
  public mutating func saveRide(_ record: RideRecord) {
    rides.removeAll { $0.startTime == record.startTime }
    rides.append(record)
    rides.sort { $0.startTime > $1.startTime }
    rides = Array(rides.prefix(100))
  }

  public func export(
    category: BackupCategory = .all, appVersion: String = "1.0.0-ios",
    at date: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current
  ) throws -> Data {
    var root: [String: Any] = [
      "format": "bms-hud-history-backup", "version": 1, "category": category.rawValue,
      "appVersion": appVersion, "exportedAt": Int64(date.timeIntervalSince1970 * 1000),
    ]
    switch category {
    case .ride:
      let records = Array(rides.prefix(100))
      root["recordCount"] = records.count
      root["records"] = records.map { encodeRide($0, backup: true) }
    case .speed:
      let records = Array(speeds.prefix(100))
      root["recordCount"] = records.count
      root["records"] = records.map {
        encodeSpeed($0, backup: true, timeZone: timeZone, locale: locale)
      }
    case .all:
      root["rides"] = rides.prefix(100).map { encodeRide($0, backup: true) }
      root["speeds"] = speeds.prefix(100).map {
        encodeSpeed($0, backup: true, timeZone: timeZone, locale: locale)
      }
    }
    return try JSONSerialization.data(
      withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
  }

  @discardableResult
  public mutating func merge(
    _ data: Data, category expected: BackupCategory = .all,
    locale: Locale = .current, timeZone: TimeZone = .current
  ) throws -> ImportResult {
    let clean = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
    guard let root = try? JSONSerialization.jsonObject(with: clean) as? [String: Any] else {
      throw HistoryBackupError.invalidJSON
    }
    guard root["format"] as? String == "bms-hud-history-backup" else {
      throw HistoryBackupError.wrongFormat
    }
    guard (integer(root["version"]) ?? 1) <= 1 else { throw HistoryBackupError.unsupportedVersion }
    guard let actual = root["category"] as? String, let category = BackupCategory(rawValue: actual)
    else { throw HistoryBackupError.categoryMismatch }
    if expected != .all && expected != category { throw HistoryBackupError.categoryMismatch }
    var ridesAdded = 0
    var speedsAdded = 0
    if category == .ride || category == .all {
      let items = category == .all ? root["rides"] as? [Any] : root["records"] as? [Any]
      var merged = Dictionary(uniqueKeysWithValues: rides.map { ($0.id, $0) })
      for item in items ?? [] {
        guard let object = item as? [String: Any], let record = decodeRide(object) else { continue }
        if var existing = merged[record.id] {
          if existing.track.isEmpty && !record.track.isEmpty { existing.track = record.track }
          if existing.telemetry.isEmpty && !record.telemetry.isEmpty {
            existing.telemetry = record.telemetry
          }
          merged[record.id] = existing
        } else {
          merged[record.id] = record
          ridesAdded += 1
        }
      }
      rides = Array(merged.values).sorted { $0.startTime > $1.startTime }.prefix(100).map { $0 }
    }
    if category == .speed || category == .all {
      let items = category == .all ? root["speeds"] as? [Any] : root["records"] as? [Any]
      var merged = Dictionary(uniqueKeysWithValues: speeds.map { ($0.id, $0) })
      for item in items ?? [] {
        guard let object = item as? [String: Any],
          let record = decodeSpeed(object, locale: locale, timeZone: timeZone)
        else { continue }
        if merged[record.id] == nil {
          merged[record.id] = record
          speedsAdded += 1
        }
      }
      speeds = Array(merged.values).sorted { $0.startTime > $1.startTime }.prefix(100).map { $0 }
    }
    return ImportResult(ridesAdded: ridesAdded, speedsAdded: speedsAdded)
  }

  private func encodeRide(_ ride: RideRecord, backup: Bool) -> [String: Any] {
    let track: [[Any]] = ride.track.map { point in
      let coord =
        backup
        ? AndroidCoordinate.toGCJ02(.init(latitude: point.latitude, longitude: point.longitude))
        : .init(latitude: point.latitude, longitude: point.longitude)
      return [
        coord.latitude, coord.longitude, point.timestamp, point.speedKmh,
        point.accuracyM as Any? ?? NSNull(),
      ]
    }
    let telemetry = ride.telemetry.compactMap { point -> [Any]? in
      guard let voltage = point.voltageV, let current = point.currentA else { return nil }
      return [point.timestamp, point.speedKmh, voltage, current]
    }
    return [
      "startTime": ride.startTime, "endTime": ride.endTime,
      "ridingDurationMs": ride.ridingDurationMs,
      "distanceKm": finite(ride.distanceKm), "maxSpeedKmh": finite(ride.maxSpeedKmh),
      "averageSpeedKmh": finite(ride.averageSpeedKmh), "maxPowerW": ride.maxPowerW.map(finite) ?? 0,
      "averagePowerW": ride.averagePowerW.map(finite) ?? 0,
      "consumedWh": ride.consumedWh.map(finite) ?? 0,
      "iosUnavailableMetrics": [
        "maxPowerW": ride.maxPowerW == nil, "averagePowerW": ride.averagePowerW == nil,
        "consumedWh": ride.consumedWh == nil,
      ],
      "track": ["version": 1, "points": track], "telemetry": ["version": 1, "points": telemetry],
      "iosSpeedTelemetry": ride.telemetry.filter { $0.voltageV == nil || $0.currentA == nil }.map {
        [$0.timestamp, $0.speedKmh] as [Any]
      },
    ]
  }

  private func encodeSpeed(_ record: SpeedRecord, backup: Bool, timeZone: TimeZone, locale: Locale)
    -> [String: Any]
  {
    let end = Date(timeIntervalSince1970: Double(record.endTime) / 1_000)
    let date = DateFormatter()
    date.locale = locale
    date.timeZone = timeZone
    if backup {
      date.dateFormat = "yyyy-MM-dd HH:mm"
      let dateText = date.string(from: end)
      date.dateFormat = "HH:mm:ss"
      return [
        "id": record.id, "name": record.name, "dateText": dateText, "time": date.string(from: end),
        "elapsedText": duration(record.elapsedMs), "maxSpeedText": decimal(record.maxSpeedKmh, 1),
        "avgSpeedText": decimal(record.averageSpeedKmh, 1),
        "distanceKmText": decimal(record.distanceKm, 2),
        "energyWhText": decimal(record.energyWh ?? 0, 2),
        "gpsAccuracyText": record.accuracyM.map { "±\(decimal($0, 0))" } ?? "±0",
        "altitudeText": record.altitudeM.map { decimal($0, 0) } ?? "0", "brakeCount": 0,
        "accelCount": 0,
        "iosUnavailableMetrics": ["energyWh": record.energyWh == nil, "accuracyM": record.accuracyM == nil,
                                  "altitudeM": record.altitudeM == nil],
        "startTime": record.startTime, "endTime": record.endTime, "elapsedMs": record.elapsedMs,
      ]
    }
    return [
      "id": record.id, "name": record.name, "startTime": record.startTime,
      "endTime": record.endTime,
      "elapsedMs": record.elapsedMs, "maxSpeedKmh": finite(record.maxSpeedKmh),
      "averageSpeedKmh": finite(record.averageSpeedKmh), "distanceKm": finite(record.distanceKm),
      "energyWh": record.energyWh.map(finite) ?? 0,
      "accuracyM": record.accuracyM.map(finite) ?? NSNull(),
      "altitudeM": record.altitudeM.map(finite) ?? NSNull(),
      "iosUnavailableMetrics": ["energyWh": record.energyWh == nil],
    ]
  }

  private func decodeRide(_ object: [String: Any]) -> RideRecord? {
    guard let start = integer(object["startTime"]), let end = integer(object["endTime"]),
      end >= start
    else { return nil }
    let trackContainer = object["track"]
    let rawTrack = (trackContainer as? [String: Any])?["points"] ?? trackContainer
    let track: [TrackPoint] = ((rawTrack as? [Any]) ?? []).compactMap { item in
      guard let values = item as? [Any], values.count >= 2,
        let latitude = number(values[0]), let longitude = number(values[1])
      else { return nil }
      let timestamp = values.count > 2 ? integer(values[2]) ?? 0 : 0
      let speed = values.count > 3 ? number(values[3]) ?? 0 : 0
      let accuracy = values.count > 4 ? number(values[4]) : nil
      let point = TrackPoint(
        latitude: latitude, longitude: longitude, timestamp: timestamp, speedKmh: speed,
        accuracyM: accuracy)
      guard point.validCoordinate, speed.isFinite,
        accuracy.map({ $0.isFinite && $0 >= 0 && $0 <= 1_000 }) ?? true
      else { return nil }
      let wgs = AndroidCoordinate.toWGS84(.init(latitude: latitude, longitude: longitude))
      return TrackPoint(
        latitude: wgs.latitude, longitude: wgs.longitude, timestamp: timestamp, speedKmh: speed,
        accuracyM: accuracy)
    }.sorted { $0.timestamp < $1.timestamp }.sampled(limit: 360)
    let rawTelemetry = (object["telemetry"] as? [String: Any])?["points"] ?? object["telemetry"]
    var telemetryByTime: [Int64: RideTelemetryPoint] = [:]
    for item in object["iosSpeedTelemetry"] as? [[Any]] ?? [] {
      guard item.count == 2, let timestamp = integer(item[0]), (start...end).contains(timestamp),
            let speed = number(item[1]), speed.isFinite, speed >= 0 else { continue }
      telemetryByTime[timestamp] = RideTelemetryPoint(timestamp: timestamp, speedKmh: speed)
    }
    for item in (rawTelemetry as? [Any]) ?? [] {
      guard let values = item as? [Any], values.count >= 4,
        let timestamp = integer(values[0]), (start...end).contains(timestamp),
        let speed = number(values[1]), speed.isFinite, speed >= 0,
        let voltage = number(values[2]), voltage.isFinite, voltage >= 0,
        let current = number(values[3]), current.isFinite
      else { continue }
      telemetryByTime[timestamp] = RideTelemetryPoint(
        timestamp: timestamp, speedKmh: speed, voltageV: voltage, currentA: current)
    }
    let metadata = object["iosUnavailableMetrics"] as? [String: Any] ?? [:]
    func metric(_ key: String) -> Double? {
      let result = number(object[key]) ?? 0
      return (metadata[key] as? Bool) == true ? nil : result.isFinite ? result : 0
    }
    return RideRecord(
      startTime: start, endTime: end,
      ridingDurationMs: max(0, integer(object["ridingDurationMs"]) ?? end - start),
      distanceKm: number(object["distanceKm"]) ?? 0,
      maxSpeedKmh: number(object["maxSpeedKmh"]) ?? 0,
      averageSpeedKmh: number(object["averageSpeedKmh"]) ?? 0, maxPowerW: metric("maxPowerW"),
      averagePowerW: metric("averagePowerW"), consumedWh: metric("consumedWh"), track: track,
      telemetry: telemetryByTime.values.sorted { $0.timestamp < $1.timestamp }.sampled(
        limit: 12_000))
  }

  private func decodeSpeed(_ object: [String: Any], locale: Locale, timeZone: TimeZone)
    -> SpeedRecord?
  {
    var elapsed =
      integer(object["elapsedMs"]).flatMap { $0 > 0 ? $0 : nil }
      ?? parseDuration(object["elapsedText"] as? String ?? "")
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    let numericStart = integer(object["startTime"]).flatMap { $0 > 0 ? $0 : nil }
    let textStart = (object["dateText"] as? String).flatMap { formatter.date(from: $0) }
      .map { Int64($0.timeIntervalSince1970 * 1_000) }
    let idStart = (object["id"] as? String).flatMap { Int64($0) }
    let startTime: Int64 =
      numericStart ?? textStart ?? idStart ?? Int64(Date().timeIntervalSince1970 * 1_000)
    let numericEnd = integer(object["endTime"]).flatMap { $0 >= startTime ? $0 : nil }
    let end: Int64 = numericEnd ?? startTime + elapsed
    if elapsed <= 0 { elapsed = Swift.max(0, end - startTime) }
    let id = (object["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(end)
    let accuracy =
      number(object["accuracyM"]) ?? number(fromLabel: object["gpsAccuracyText"] as? String)
    let altitude =
      number(object["altitudeM"]) ?? number(fromLabel: object["altitudeText"] as? String)
    let unavailable = object["iosUnavailableMetrics"] as? [String: Bool] ?? [:]
    return SpeedRecord(
      id: id, name: object["name"] as? String ?? "车辆名称", startTime: startTime, endTime: end,
      elapsedMs: elapsed,
      maxSpeedKmh: compat(object, "maxSpeedKmh", "maxSpeedText"),
      averageSpeedKmh: compat(object, "averageSpeedKmh", "avgSpeedText"),
      distanceKm: compat(object, "distanceKm", "distanceKmText"),
      energyWh: unavailable["energyWh"] == true ? nil : compat(object, "energyWh", "energyWhText"),
      accuracyM: unavailable["accuracyM"] == true ? nil : accuracy,
      altitudeM: unavailable["altitudeM"] == true ? nil : altitude
    )
  }

  private func parseDuration(_ text: String) -> Int64 {
    let parts = text.split(separator: ":").compactMap { Int64($0) }
    guard parts.count == 3 else { return 0 }
    return max(0, (parts[0] * 3_600 + parts[1] * 60 + parts[2]) * 1_000)
  }
  private func duration(_ ms: Int64) -> String {
    let s = max(0, ms) / 1_000
    return String(format: "%02lld:%02lld:%02lld", s / 3_600, s % 3_600 / 60, s % 60)
  }
  private func decimal(_ value: Double, _ places: Int) -> String {
    String(format: "%.*f", places, finite(value))
  }
  private func compat(_ object: [String: Any], _ numeric: String, _ text: String) -> Double {
    if let value = number(object[numeric]) { return value.isFinite ? value : 0 }
    return number(fromLabel: object[text] as? String) ?? 0
  }
  private func number(fromLabel text: String?) -> Double? {
    guard let text else { return nil }
    let filtered = String(text.filter { $0.isNumber || $0 == "." || $0 == "-" })
    return Double(filtered).flatMap { $0.isFinite ? $0 : nil }
  }
  private func number(_ raw: Any?) -> Double? {
    guard let raw, !(raw is NSNull), let value = raw as? NSNumber else { return nil }
    return value.doubleValue
  }
  private func integer(_ raw: Any?) -> Int64? {
    guard let raw, !(raw is NSNull), let value = raw as? NSNumber else { return nil }
    let double = value.doubleValue
    guard double.isFinite, double >= Double(Int64.min), double <= Double(Int64.max) else {
      return nil
    }
    return value.int64Value
  }
  private func finite(_ value: Double) -> Double { value.isFinite ? value : 0 }
}
