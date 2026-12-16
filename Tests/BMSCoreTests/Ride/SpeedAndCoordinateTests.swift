import Foundation
import Testing

@testable import BMSCore

struct SpeedAndCoordinateTests {
  let base: Int64 = 1_700_000_000_000

  @Test func standaloneSpeedSessionKeepsMissingEnergyUnknown() throws {
    var session = SpeedSession()
    session.start(at: base)
    session.update(timestamp: base + 1_000, speedKmh: 36)
    session.update(timestamp: base + 2_000, speedKmh: 36, powerW: .nan)
    let stopped = session.stop(at: base + 2_000)
    let record = try #require(stopped)
    #expect(record.energyWh == nil)
    #expect(record.distanceKm == 0.02)
    session.reset()
    session.start(at: base + 10_000)
    session.update(timestamp: base + 11_000, speedKmh: 0, powerW: 0)
    #expect(session.current?.energyWh == 0)
  }

  @Test func controllerAndGpsSpeedValidateUnitsAndFallback() {
    let calculated = VehicleSpeed.controller(rpm: 600, circumferenceMm: 1_800, reductionRatio: 2)
    #expect(abs((calculated ?? 0) - 32.4) < 1e-10)
    #expect(
      abs(
        (VehicleSpeed.controller(rpm: 600, circumferenceMm: 1_800, reductionRatio: 2, polePairs: 3)
          ?? 0) - 10.8) < 1e-10)
    #expect(VehicleSpeed.controller(rpm: 100, circumferenceMm: 100) == nil)
    #expect(VehicleSpeed.controller(directKmh: .infinity, rpm: 50, circumferenceMm: 800) == nil)
    #expect(
      VehicleSpeed.resolve(source: "auto", gps: 15, controller: nil, correctionPercent: 10) == 16.5)
    #expect(VehicleSpeed.resolve(source: "auto", gps: 15, controller: 18) == 18)
    #expect(SpeedMath.correction(instrument: 33, gps: 30) == 10)
  }

  @Test func speedSessionIgnoresSuspensionAndPreservesMeasurement() throws {
    var session = SpeedSession()
    session.update(timestamp: base - 1_000, speedKmh: 20)
    session.start(at: base)
    session.update(timestamp: base + 1_000, speedKmh: 36, powerW: 100, accuracyM: 3)
    session.update(timestamp: base + 20_000, speedKmh: 36, powerW: 100)
    let stopped = session.stop(name: "  ", at: base + 21_000)
    let record = try #require(stopped)
    #expect(record.name == "车辆")
    #expect(record.distanceKm == 0.01)
    #expect(record.energyWh == 100.0 / 3_600)
    #expect(record.averageSpeedKmh < 2)
    #expect(record.accuracyM == 3)
    #expect(!session.running)
  }

  @Test func gpsFilterRejectsInvalidCoordinatesAndOutliers() {
    var filter = GPSFilter()
    #expect(filter.update(TrackPoint(latitude: 0, longitude: 0, timestamp: base)) == nil)
    let first = TrackPoint(
      latitude: 30, longitude: 114, timestamp: base, speedKmh: 36, accuracyM: 5)
    #expect(filter.update(first, reportedSpeedMps: 10) != nil)
    let jump = TrackPoint(
      latitude: 31, longitude: 114, timestamp: base + 1_000, speedKmh: 36, accuracyM: 5)
    #expect(filter.update(jump, reportedSpeedMps: 10) == nil)
    filter.reset()
    #expect(filter.update(TrackPoint(latitude: .nan, longitude: 114, timestamp: base)) == nil)
  }

  @Test func chinaCoordinateConversionMatchesAndroidReferenceAndRoundTrips() {
    let wgs = AndroidCoordinate.Coordinate(latitude: 39.908823, longitude: 116.397470)
    let gcj = AndroidCoordinate.toGCJ02(wgs)
    #expect(abs(gcj.latitude - 39.9102264981) < 1e-6)
    #expect(abs(gcj.longitude - 116.4037135824) < 1e-6)
    let reversed = AndroidCoordinate.toWGS84(gcj)
    #expect(abs(reversed.latitude - wgs.latitude) < 1e-7)
    #expect(abs(reversed.longitude - wgs.longitude) < 1e-7)
    let london = AndroidCoordinate.Coordinate(latitude: 51.5074, longitude: -0.1278)
    #expect(
      AndroidCoordinate.toGCJ02(london) == london && AndroidCoordinate.toWGS84(london) == london)
  }
}
