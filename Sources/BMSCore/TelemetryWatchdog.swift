import Foundation

/// Uses a monotonic clock supplied by the transport so wall-clock changes do not
/// keep stale telemetry alive. Every connection owns an independent watchdog.
public struct TelemetryWatchdog: Sendable {
    public enum Status: Sendable { case waiting, live, stale }
    public let timeout: TimeInterval
    public private(set) var status = Status.waiting
    private var deadline: TimeInterval?
    private var lastEventAt: TimeInterval?

    public init(timeout: TimeInterval = 4) {
        self.timeout = timeout.isFinite && timeout > 0 ? timeout : 4
    }

    public mutating func start(at uptime: TimeInterval) {
        reset()
        guard uptime.isFinite, uptime >= 0 else { return }
        deadline = uptime + timeout
        lastEventAt = uptime
    }

    public mutating func received(at uptime: TimeInterval) {
        guard uptime.isFinite, uptime >= 0, uptime >= (lastEventAt ?? 0) else { return }
        status = .live
        deadline = uptime + timeout
        lastEventAt = uptime
    }

    /// Returns true once per timeout window until a valid reading arrives.
    public mutating func timedOut(at uptime: TimeInterval) -> Bool {
        guard uptime.isFinite, let deadline, uptime >= deadline else { return false }
        status = .stale
        self.deadline = uptime + timeout
        lastEventAt = uptime
        return true
    }

    public mutating func reset() {
        status = .waiting
        deadline = nil
        lastEventAt = nil
    }
}
