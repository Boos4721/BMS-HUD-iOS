import Testing
@testable import BMSCore

struct JiazhouTests {
    let probe: [UInt8] = [96, 162, 0, 5, 146, 162, 68, 83, 12]
    let reply: [UInt8] = [96, 164, 0, 13, 152, 72, 0xd0, 0xab, 0xcd, 3, 232, 45, 0xcc, 245, 37, 0, 2]
    let setup: [UInt8] = [96, 160, 0, 1, 0, 96, 163, 0, 1, 0]

    @Test func negotiation() {
        let d = Jiazhou()
        #expect(d.poll() == [[96, 162, 0, 2, 1, 244]])
        #expect(d.ingest(setup + [96,162,0,2,145,192] + reply).isEmpty)
        #expect(d.step == .discovery)
        _ = d.ingest(probe)
        #expect(d.poll() == [[96, 160, 0, 2, 0, 12]])
        #expect(d.model == "DS")
        _ = d.ingest(Array(setup.prefix(5)))
        #expect(d.poll() == [[96, 163, 0, 2, 1, 12]])
        _ = d.ingest(Array(setup.suffix(5)))
        #expect(d.poll()[0].count == 36)
        d.reset()
        #expect(d.model == nil && d.step == .discovery)
    }
    @Test func streaming() throws {
        let data = [UInt8(8),96,162,255,255] + probe + setup + reply + reply
        for cut in 0...data.count {
            let d = Jiazhou()
            let rows = d.ingest(Array(data.prefix(cut))) + d.ingest(Array(data.dropFirst(cut)))
            #expect(rows.count == 2)
            let row = try #require(rows.first)
            #expect(row.values["busCurrentA"] == -85 && row.values["motorRpm"] == 1000)
            #expect(row.values["phaseCurrentSingleA"] == 245 && row.uncalibrated)
            #expect(row.text["gearText"] == "2")
        }
    }
    @Test func sentinelAndUntrustedValues() throws {
        let d = Jiazhou()
        _ = d.ingest(probe + setup)
        #expect(d.ingest([96,164,0,2,0x91,5,96,164,0,2,0x98,0xd1]).isEmpty)
        let row = try #require(d.ingest([96,164,0,15,0x98,0xcd,1,224,0xce,0,255,255,255,80,25,12,30,0,1]).first)
        #expect(row.raw["busVoltageV"] == 480 && row.values["busVoltageV"] == nil)
        #expect(row.raw["busCurrentA"] == nil && row.values["powerW"] == nil)
    }
}
