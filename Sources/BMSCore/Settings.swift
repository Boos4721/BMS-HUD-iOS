import Foundation

public struct UserSettings: Sendable, Codable, Equatable {
    public var batteryProfile = "ant"
    public var controllerProfile = "jiazhou"
    public var batteryChannel = "default"
    public var batteryMatchCode = ""
    public var controllerNameFilter = ""
    public var batteryNameFilter = ""
    public var vehicleName = "车辆"
    public var theme = "system"
    public var gaugeMode = "power"
    public var powerGaugeMaximum = 10_000.0
    public var speedGaugeMaximum = 120.0
    public var speedSource = "gps"
    public var tireCircumferenceMM = 0.0
    public var reductionRatio = 1.0
    public var polePairs: Double?
    public var speedCorrectionPercent = 0.0
    public var autoStartRide = true
    public var keepAwake = true
    public var dashboardKeys = ["speedKmh", "voltageV", "currentA", "powerW"]
    public init() {}
}

@MainActor
@Observable public final class HUDState {
    public var settings: UserSettings
    public var battery: Reading?
    public var controller: Reading?
    public var batteryOnline = false
    public var controllerOnline = false
    public var locationSpeedKmh: Double?
    public var rangeKm: Double?
    public var diagnostic = ""
    public var connectionPhase = "disconnected"
    public var ride: RideRecord?
    public var history = HistoryArchive()
    public init(settings: UserSettings = UserSettings()) { self.settings = settings }
    public var speedKmh: Double? {
        locationSpeedKmh.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
    public func display(_ key: String) -> String {
        let trustedBattery = battery.flatMap { $0.uncalibrated ? nil : $0 }
        let trustedController = controller.flatMap { $0.uncalibrated ? nil : $0 }
        if key == "powerW" {
            guard let p = trustedBattery?.measurement(key) ?? trustedController?.measurement("powerW") else { return "--" }
            return String(format: "%.0f", p)
        }
        if key == "batteryRemainingPercent" {
            guard let value = trustedBattery?.measurement(key) ?? trustedBattery?.measurement("soc") else { return "--" }
            return String(format: "%.0f%%", value)
        }
        let value = key == "speedKmh" ? speedKmh : trustedBattery?.measurement(key) ?? trustedController?.measurement(key)
        guard let value else { return controller?.text[key] ?? battery?.text[key] ?? "--" }
        return String(format: "%.1f", value)
    }
}

public enum DashboardMetric {
    public static let labels: [(String,String,String)] = [
        ("speedKmh", "速度", "km/h"), ("voltageV", "电池电压", "V"),
        ("currentA", "电池电流", "A"), ("powerW", "功率", "W"),
        ("soc", "电量", "%"), ("cellDeltaMv", "压差", "mV"),
        ("batteryTemperatureC", "电池温度", "°C"), ("remainingAh", "剩余容量", "Ah"),
        ("busVoltageV", "控制器电压", "V"), ("busCurrentA", "控制器电流", "A"),
        ("phaseCurrentSingleA", "相线电流", "A"), ("motorRpm", "电机转速", "rpm")
    ]
}
