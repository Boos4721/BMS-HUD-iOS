import Testing
@testable import BMSCore

struct TelemetryWatchdogTests {
    @Test func missingFirstReadingAndSilenceRecoverAtFourSeconds() {
        var health = TelemetryWatchdog()
        let unstarted = health.timedOut(at: 100)
        #expect(!unstarted)
        health.start(at: 100)
        #expect(health.status == .waiting)
        let firstTimeout = [health.timedOut(at: 103.999), health.timedOut(at: 104)]
        #expect(firstTimeout == [false, true])
        #expect(health.status == .stale)
        let retry = [health.timedOut(at: 104), health.timedOut(at: 107.999), health.timedOut(at: 108)]
        #expect(retry == [false, false, true])
        health.received(at: 108.5)
        #expect(health.status == .live)
        let laterTimeout = [health.timedOut(at: 112.499), health.timedOut(at: 112.5)]
        #expect(laterTimeout == [false, true])
    }

    @Test func validReadingsExtendTheDeadlineAndSessionsStayIndependent() {
        var battery = TelemetryWatchdog(timeout: 12)
        var controller = TelemetryWatchdog(timeout: 4)
        battery.start(at: 0)
        controller.start(at: 0)
        controller.received(at: 3.5)
        let motorChecks = [controller.timedOut(at: 4), controller.timedOut(at: 7.5)]
        let batteryCheck = battery.timedOut(at: 7.5)
        #expect(motorChecks == [false, true])
        #expect(!batteryCheck)
        #expect(battery.status == .waiting)
        let batteryTimeout = battery.timedOut(at: 12)
        #expect(batteryTimeout)
        controller.received(at: 12)
        #expect(controller.status == .live)
        #expect(battery.status == .stale)
    }

    @Test func resetDisarmsTheTimerAndAReconnectStartsFresh() {
        var health = TelemetryWatchdog()
        health.start(at: 1)
        health.received(at: 2)
        health.reset()
        #expect(health.status == .waiting)
        let afterReset = health.timedOut(at: 1_000)
        #expect(!afterReset)
        health.start(at: 1_000)
        let afterReconnect = [health.timedOut(at: 1_003.999), health.timedOut(at: 1_004)]
        #expect(afterReconnect == [false, true])
    }

    @Test func invalidAndBackwardsClockReadingsCannotRefreshData() {
        #expect(TelemetryWatchdog(timeout: .nan).timeout == 4)
        #expect(TelemetryWatchdog(timeout: 0).timeout == 4)
        #expect(TelemetryWatchdog(timeout: -1).timeout == 4)
        var health = TelemetryWatchdog()
        health.start(at: .infinity)
        let invalidStart = health.timedOut(at: 10)
        #expect(!invalidStart)
        health.start(at: 10)
        health.received(at: 9)
        health.received(at: .nan)
        health.received(at: .infinity)
        #expect(health.status == .waiting)
        let checks = [health.timedOut(at: .nan), health.timedOut(at: .infinity),
                      health.timedOut(at: -1), health.timedOut(at: 14)]
        #expect(checks == [false, false, false, true])
        health.received(at: 13)
        #expect(health.status == .stale)
    }
}
