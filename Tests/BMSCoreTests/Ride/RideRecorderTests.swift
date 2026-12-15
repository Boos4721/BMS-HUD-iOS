import Foundation
import Testing

@testable import BMSCore

struct RideRecorderTests {
  let base: Int64 = 1_700_000_000_000

  @Test func standaloneRecognizesMotionAndBackdatesStop() throws {
    var recorder = RideRecorder()
    for i in 0...10 {
      let t = base + Int64(i) * 1_000
      let point = TrackPoint(latitude: 30 + Double(i) * 0.00005, longitude: 114, timestamp: t)
      recorder.update(
        RideInput(
          timestamp: t, online: true, speedKmh: 20, gpsSpeedKmh: 20,
          accelerationStdDev: 0.05, point: point))
    }
    #expect(recorder.isRiding && !recorder.isManual)
    var finished: RideRecord?
    for i in 11...240 {
      let point = TrackPoint(
        latitude: 30.0005, longitude: 114,
        timestamp: base + Int64(i) * 1_000)
      let result = recorder.update(
        RideInput(
          timestamp: base + Int64(i) * 1_000, online: true,
          gpsSpeedKmh: 0, accelerationStdDev: 0.001, point: point))
      finished = result ?? finished
    }
    let ride = try #require(finished)
    #expect(!recorder.isRiding)
    #expect(ride.startTime == base && ride.endTime == base + 10_000)
    #expect(ride.track.count > 1 && ride.telemetry.count == 11)
    #expect(abs(ride.distanceKm - 20 / 360.0) < 1e-9)
    #expect(ride.consumedWh == nil && ride.maxPowerW == nil)
    #expect(ride.telemetry.allSatisfy { $0.voltageV == nil && $0.currentA == nil })
  }

  @Test func automaticNeedsEvidenceAndRespectsToggle() {
    var recorder = RideRecorder()
    for i in 0...20 {
      recorder.update(
        RideInput(
          timestamp: base + Int64(i) * 1_000, online: true, speedKmh: 35,
          gpsSpeedKmh: 35, accelerationStdDev: i > 10 ? 0.05 : nil, autoStart: i <= 10))
    }
    #expect(!recorder.isRiding)
  }

  @Test func controllerSpeedAndPhoneMotionCanRecordWithoutBmsOrGps() {
    var recorder = RideRecorder()
    for i in 0...10 {
      recorder.update(
        RideInput(
          timestamp: base + Int64(i) * 1_000, online: true,
          speedKmh: 30, accelerationStdDev: 0.05))
    }
    #expect(recorder.isRiding && recorder.current?.consumedWh == nil)
    var finished: RideRecord?
    for i in 11...200 {
      let result = recorder.update(
        RideInput(
          timestamp: base + Int64(i) * 1_000, online: true,
          speedKmh: 0, accelerationStdDev: 0.001))
      finished = result ?? finished
    }
    #expect(finished != nil)
    #expect(finished?.consumedWh == nil)
  }

  @Test func manualContinuesOfflineAndSkipsSuspension() throws {
    var recorder = RideRecorder()
    recorder.start(at: base)
    recorder.start(at: base + 500)
    recorder.update(
      RideInput(timestamp: base + 1_000, online: true, speedKmh: 36, voltageV: 60, currentA: 10))
    recorder.update(
      RideInput(timestamp: base + 2_000, online: true, speedKmh: 36, voltageV: 60, currentA: -10))
    recorder.update(RideInput(timestamp: base + 20_000, online: false, speedKmh: 36))
    recorder.update(RideInput(timestamp: base + 500, online: true, speedKmh: 999))
    #expect(recorder.isManual)
    let stopped = recorder.stop(at: base + 21_000)
    let ride = try #require(stopped)
    #expect(abs(ride.distanceKm - 0.03) < 1e-9)
    #expect(ride.maxSpeedKmh == 36 && ride.maxPowerW == 600 && ride.averagePowerW == 0)
    #expect(ride.consumedWh == 600.0 / 3_600)
    #expect(recorder.stop(at: base + 22_000) == nil)
    #expect(try JSONDecoder().decode(RideRecord.self, from: JSONEncoder().encode(ride)) == ride)
  }

  @Test func poweredVehicleStopsWhenBothDevicesGoOffline() throws {
    var recorder = RideRecorder()
    for i in 0...10 {
      recorder.update(
        RideInput(
          timestamp: base + Int64(i) * 1_000, online: true, speedKmh: 22,
          gpsSpeedKmh: 22, voltageV: 60, currentA: 10))
    }
    let stopped = recorder.update(RideInput(timestamp: base + 11_000, online: false))
    let end = try #require(stopped)
    #expect(end.ridingDurationMs == 10_000)
    #expect(end.consumedWh ?? 0 > 0)
    #expect(end.telemetry.last?.timestamp == end.endTime)
  }
}
