import Foundation

public struct DeviceSample: Sendable, Equatable {
    public var role: Role
    public var peripheralID: UUID
    public var name: String
    public var reading: Reading
    public var timestamp: Date
    public init(role: Role, peripheralID: UUID, name: String, reading: Reading, timestamp: Date = .now) {
        self.role = role
        self.peripheralID = peripheralID
        self.name = name
        self.reading = reading
        self.timestamp = timestamp
    }
}

@MainActor @Observable public final class TelemetryHub {
    public private(set) var battery: Reading?
    public private(set) var controller: Reading?
    public private(set) var batteryAt: Date?
    public private(set) var controllerAt: Date?
    public private(set) var batteryID: UUID?
    public private(set) var controllerID: UUID?
    public private(set) var batteryName = ""
    public private(set) var controllerName = ""
    public var changed: (@MainActor (Role) -> Void)?
    public init() {}
    public func update(_ sample: DeviceSample) {
        switch sample.role {
        case .battery:
            battery = sample.reading
            batteryID = sample.peripheralID
            batteryName = sample.name
            batteryAt = sample.timestamp
        case .motor:
            controller = sample.reading
            controllerID = sample.peripheralID
            controllerName = sample.name
            controllerAt = sample.timestamp
        }
        changed?(sample.role)
    }
    public func clear(_ role: Role) {
        switch role {
        case .battery: battery = nil; batteryAt = nil; batteryID = nil; batteryName = ""
        case .motor: controller = nil; controllerAt = nil; controllerID = nil; controllerName = ""
        }
        changed?(role)
    }
}
