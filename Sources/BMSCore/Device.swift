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

    /// Shared metric names keep the dashboard and device pages in the same units.
    public func measurement(_ key: String) -> Double? {
        guard !uncalibrated else { return nil }
        let cells = cells.filter { $0.isFinite && $0 > 0 }
        let number: Double?
        switch key {
        case "cellDeltaMv": number = values[key] ?? values["deltaV"].map { $0 * 1_000 }
        case "batteryTemperatureC": number = values[key] ?? values["temperatureC"]
        case "batteryMosC": number = values[key] ?? values["mosTemperatureC"]
        case "controllerPowerW": number = values[key] ?? values["powerW"]
        case "highCellV": number = values[key] ?? cells.max()
        case "lowCellV": number = values[key] ?? cells.min()
        case "averageCellV": number = values[key] ?? (cells.isEmpty ? nil : cells.reduce(0, +) / Double(cells.count))
        default: number = values[key]
        }
        return number.flatMap { $0.isFinite ? $0 : nil }
    }
}
