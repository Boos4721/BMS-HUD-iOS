import Testing
@testable import BMSCore

struct ChannelTests {
    func io(_ service: String, _ uuid: String, rx: Bool = true, tx: Bool = true) -> Channel.Endpoint {
        .init(service, uuid, notify: rx, write: tx, fast: tx)
    }
    @Test func pairing() throws {
        #expect(Role.battery.profiles.count == 12 && Role.motor.profiles.count == 16)
        for name in ["JZ-12", "DS11_1", "E300 Pro Max", "E260Max", "jiazhou"] {
            #expect(Role.motor.suggest(name) == "jiazhou")
        }
        #expect(Role.motor.suggest("E3000") == nil)
        let list = [io("FE59", "01"),io("fff0","FFF1",tx:false),io("fff0","FFF2",rx:false)]
        let c = try #require(Channel.select(list, profile:"lingbo"))
        #expect(c.inputs == [1] && c.output == 2)
        #expect(Channel.select(Array(list.prefix(1)), profile:"jiazhou") == nil)
        #expect(Channel.select(list, profile:"jiazhou")?.withoutResponse == true)
        #expect(Channel.select(list, profile:"ant", antChannel:"fff3-fff4") == nil)
    }
    @Test func channels() {
        let all = [io("FF00","ff01"),io("FF00","ff02"),io("ff00","ff03"), io("ffe0","ffe1"),io("ffe0","ffe2")]
        #expect(Channel.select(all, profile:"huajiyuan")?.inputs == [0,1,2])
        #expect(Channel.select(all, profile:"zhike")?.bootstrap == 4)
        #expect(Channel.select(all, profile:"jbd")?.output == 1)
        #expect(Channel.select(all, profile:"jk")?.output == 3)
        #expect(Channel.select(all, profile:"tianneng")?.inputs == [4])
        #expect(Channel.select(all, profile:"lanbao")?.output == 4)
        #expect(Channel.select(all, profile:"xiaohao") == nil)
        #expect(Channel.select([io("1","fff4"),io("2","fff3")], profile:"ant", antChannel:"fff3-fff4")?.output == 1)
    }
}
