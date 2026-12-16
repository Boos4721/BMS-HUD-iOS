import Foundation
import Testing
@testable import BMSCore

struct DemoDataTests {
    @Test func demoHistoryHasReplayableTracksAndRoundTrips() throws {
        let demo = DemoData.history(at: Date(timeIntervalSince1970: 1_700_000_000))
        let ride = try #require(demo.rides.first)
        #expect(ride.track.count == 61 && ride.telemetry.count == 61)
        #expect(ride.track.allSatisfy { $0.validCoordinate && $0.timestamp >= ride.startTime && $0.timestamp <= ride.endTime })
        #expect(ride.telemetry.allSatisfy { $0.voltageV != nil && $0.currentA != nil })
        var restored = HistoryArchive()
        let imported = try restored.merge(demo.export())
        #expect(imported == ImportResult(ridesAdded: 1, speedsAdded: 1))
        #expect(restored.rides.first?.track.count == ride.track.count)
        #expect(restored.speeds.first?.id == "demo-speed")
    }
}
