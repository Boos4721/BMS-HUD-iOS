import Foundation

/// Deliberately excludes device names, UUIDs, passwords, coordinates and free text.
public struct ConnectionDiagnostics: Encodable, Sendable {
    public struct Channel: Encodable, Sendable {
        public let role: Role
        public let profile: String
        public let connected: Bool
        public let status: String
        public let uncalibrated: Bool
        public let values: [String: Double]
        public let peakValues: [String: Double]
        public let raw: [String: Int64]

        public init(role: Role, profile: String, connected: Bool, status: TelemetryWatchdog.Status,
                    reading: Reading?, peakValues: [String: Double] = [:]) {
            self.role = role
            self.profile = role.profiles[profile] == nil ? "unknown" : profile
            self.connected = connected
            self.status = switch status { case .waiting: "waiting"; case .live: "live"; case .stale: "stale" }
            uncalibrated = reading?.uncalibrated ?? false
            let keys: Set<String> = ["voltageV", "currentA", "soc", "temperatureC", "busVoltageV", "busCurrentA",
                                     "motorRpm", "phaseCurrentSingleA", "mosTemperatureC", "motorTemperatureC",
                                     "controllerTemperatureC", "rawFaultCode"]
            values = reading?.uncalibrated == true ? [:] : (reading?.values ?? [:]).filter { keys.contains($0.key) && $0.value.isFinite }
            self.peakValues = reading?.uncalibrated == true ? [:] : peakValues.filter { keys.contains($0.key) && $0.value.isFinite }
            raw = (reading?.raw ?? [:]).filter { keys.contains($0.key) }
        }
    }

    public let format = "bms-hud-diagnostics"
    public let version = 1
    public let demo: Bool
    public let channels: [Channel]
    public init(demo: Bool, channels: [Channel]) {
        self.demo = demo
        self.channels = channels
    }
    public func export() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
