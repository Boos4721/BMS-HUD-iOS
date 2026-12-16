import Foundation
import Testing
@testable import BMSCore

struct ConnectionDiagnosticsTests {
    @Test func exportAllowsOnlyKnownMetricsAndNeverIncludesDeviceText() throws {
        let sample = Reading(values: ["busVoltageV": 72, "busCurrentA": .infinity, "privateValue": 123],
                             text: ["deviceName": "PRIVATE-NAME", "password": "PRIVATE-PASSWORD"],
                             raw: ["busVoltageV": 720, "secret": 321])
        let channel = ConnectionDiagnostics.Channel(role: .motor, profile: "jiazhou", connected: true, status: .live,
                                                    reading: sample, peakValues: ["busVoltageV": 74, "privateValue": 99])
        let data = try ConnectionDiagnostics(demo: false, channels: [channel]).export()
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("PRIVATE") && !text.contains("privateValue") && !text.contains("secret"))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(root["channels"] as? [[String: Any]])
        #expect(rows.first?["values"] as? [String: Double] == ["busVoltageV": 72])
        #expect(rows.first?["raw"] as? [String: Int64] == ["busVoltageV": 720])
        #expect(rows.first?["peakValues"] as? [String: Double] == ["busVoltageV": 74])
        #expect(rows.first?["status"] as? String == "live")
    }

    @Test func uncalibratedExportsOnlyRawReadingsAndUnknownProfilesAreRedacted() {
        let channel = ConnectionDiagnostics.Channel(role: .motor, profile: "PRIVATE-PROFILE", connected: false, status: .stale,
            reading: Reading(values: ["busVoltageV": 72], raw: ["busVoltageV": 720], uncalibrated: true),
            peakValues: ["busVoltageV": 75])
        #expect(channel.values.isEmpty && channel.uncalibrated)
        #expect(channel.peakValues.isEmpty)
        #expect(channel.raw == ["busVoltageV": 720])
        #expect(channel.profile == "unknown" && channel.status == "stale")
        let waiting = ConnectionDiagnostics.Channel(role: .battery, profile: "ant", connected: false, status: .waiting, reading: nil)
        #expect(waiting.values.isEmpty && waiting.raw.isEmpty && waiting.status == "waiting")
    }
}
