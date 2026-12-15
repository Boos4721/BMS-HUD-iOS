import Testing
import BMSCore

struct CoreSmokeTests {
    @Test func deviceCatalogAndJiazhouAreReady() {
        #expect(Role.battery.profiles.count == 12)
        #expect(Role.motor.profiles.count == 16)
        #expect(Role.motor.suggest("DS11_1") == "jiazhou")
        let decoder = Jiazhou()
        #expect(decoder.pollInterval == 0.5)
        #expect(decoder.poll().first == [0x60,0xa2,0,2,1,0xf4])
    }
}
