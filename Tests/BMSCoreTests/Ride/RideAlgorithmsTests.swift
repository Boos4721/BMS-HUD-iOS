import Foundation
import Testing

@testable import BMSCore

struct RideAlgorithmsTests {
  @Test func antimeridianDistanceUsesShortPath() {
    let first = TrackPoint(latitude: 0, longitude: 179.999, timestamp: 1_000)
    let second = TrackPoint(latitude: 0, longitude: -179.999, timestamp: 2_000)
    #expect(first.distance(to: second) < 300)
  }

  @Test func corruptTracksAreFilteredAndDuplicateSamplesAreResolved() throws {
    let json =
      #"{"format":"bms-hud-history-backup","version":1,"category":"ride","records":[{"startTime":1000,"endTime":3000,"track":[[30,114,2000,10,null],[0,0,2000,10,null],[30,114,1000,10,-1]],"telemetry":[[2000,10,50,1],[2000,11,51,2],[4000,2,50,1],[3000,10,-5,1],[3000,10,50,1]]}]}"#
      .data(using: .utf8)!
    var archive = HistoryArchive()
    #expect(try archive.merge(json).ridesAdded == 1)
    let ride = try #require(archive.rides.first)
    #expect(ride.track.count == 1)
    #expect(ride.track.first?.timestamp == 2_000)
    #expect(ride.telemetry.count == 2)
    #expect(ride.telemetry[0].timestamp == 2_000)
    #expect(ride.telemetry[0].speedKmh == 11)
  }

  @Test func manualStartCannotAccidentallyResetAnActiveRecording() {
    var recorder = RideRecorder()
    recorder.start(at: 1_000)
    recorder.update(RideInput(timestamp: 2_000, online: false, speedKmh: 10))
    recorder.start(at: 3_000)
    #expect(recorder.isManual)
    #expect(recorder.current?.startTime == 1_000)
  }

  @Test func badAndBackwardsGPSSamplesAreRejected() {
    var filter = GPSFilter()
    let point = TrackPoint(
      latitude: 30, longitude: 114, timestamp: 1_000, speedKmh: 30, accuracyM: 2)
    #expect(filter.update(point, reportedSpeedMps: 8) != nil)
    #expect(
      filter.update(
        TrackPoint(
          latitude: 30.0001, longitude: 114, timestamp: 900,
          speedKmh: 30, accuracyM: 2)) == nil)
    #expect(
      filter.update(
        TrackPoint(
          latitude: 30, longitude: 114, timestamp: 2_000,
          speedKmh: 100, accuracyM: 99)) == nil)
  }
}
