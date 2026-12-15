import Foundation

public protocol DeviceProtocol: AnyObject {
    var pollInterval: TimeInterval { get }
    func reset()
    func initialCommands() -> [[UInt8]]
    func poll() -> [[UInt8]]
    func ingest(_ bytes: [UInt8]) -> [Reading]
    var notice: String? { get }
}

public extension DeviceProtocol {
    var notice: String? { nil }
    func initialCommands() -> [[UInt8]] { [] }
}

public protocol BMSProtocol: DeviceProtocol {}
public protocol ControllerProtocol: DeviceProtocol {}

public struct Reading: Equatable, Sendable {
    public var values: [String: Double]
    public var text: [String: String]
    public var cells: [Double]
    public var temperatures: [Double]
    public var raw: [String: Int64]
    public var uncalibrated: Bool

    public init(values: [String: Double] = [:], text: [String: String] = [:],
                cells: [Double] = [], temperatures: [Double] = [], raw: [String: Int64] = [:],
                uncalibrated: Bool = false) {
        self.values = values
        self.text = text
        self.cells = cells
        self.temperatures = temperatures
        self.raw = raw
        self.uncalibrated = uncalibrated
    }
}
