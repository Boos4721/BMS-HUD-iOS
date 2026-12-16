import SwiftUI
import BMSCore

enum Instrument: String, Identifiable {
    case capacityAh, remainingAh, soc, powerW, voltageV, currentA, cellDeltaMv
    case batteryTemperatureC, balanceTemperatureC, batteryMosC, highCellV, lowCellV, averageCellV
    case cycleCount, soh, rangeKm, speedKmh
    case busVoltageV, busCurrentA, controllerPowerW, motorRpm, controllerTemperatureC
    case mosTemperatureC, motorTemperatureC, throttleVoltageV, throttlePercent
    case controllerSupplyVoltageV, controllerSpeedKmh, phaseCurrentSingleA, phaseCurrentPeakA
    case phaseCurrentRmsA, phaseCurrentA, phaseCurrentC, weakeningCurrentA

    var id: String { rawValue }
    var style: (title: String, unit: String, digits: Int, icon: String, color: Color) {
        switch self {
        case .capacityAh: ("总容量", "Ah", 1, "battery.100percent", .green)
        case .remainingAh: ("剩余容量", "Ah", 1, "battery.50percent", .blue)
        case .soc: ("剩余电量", "%", 0, "percent", .blue)
        case .powerW: ("电池功率", "W", 0, "bolt.circle.fill", .pink)
        case .voltageV: ("电池电压", "V", 2, "bolt.fill", .blue)
        case .currentA: ("电池电流", "A", 1, "arrow.left.arrow.right", .teal)
        case .cellDeltaMv: ("电芯压差", "mV", 0, "triangle.fill", .purple)
        case .batteryTemperatureC: ("电池温度", "°C", 1, "thermometer.medium", .orange)
        case .balanceTemperatureC: ("均衡温度", "°C", 1, "thermometer.medium", .green)
        case .batteryMosC, .mosTemperatureC: ("功率管温度", "°C", 1, "thermometer.medium", .pink)
        case .highCellV: ("最高单体", "V", 3, "arrow.up.circle.fill", .pink)
        case .lowCellV: ("最低单体", "V", 3, "arrow.down.circle.fill", .orange)
        case .averageCellV: ("平均单体", "V", 3, "equal.circle.fill", .green)
        case .cycleCount: ("循环次数", "次", 0, "arrow.triangle.2.circlepath", .blue)
        case .soh: ("健康度", "%", 0, "heart.fill", .green)
        case .rangeKm: ("剩余续航", "km", 1, "road.lanes", .blue)
        case .speedKmh: ("速度", "km/h", 1, "speedometer", .blue)
        case .busVoltageV: ("母线电压", "V", 1, "bolt.fill", .blue)
        case .busCurrentA: ("母线电流", "A", 1, "waveform.path.ecg", .teal)
        case .controllerPowerW: ("控制器功率", "W", 0, "bolt.circle.fill", .blue)
        case .motorRpm: ("电机转速", "rpm", 0, "gearshape.fill", .green)
        case .controllerTemperatureC: ("电控温度", "°C", 1, "thermometer.medium", .pink)
        case .motorTemperatureC: ("电机温度", "°C", 1, "thermometer.medium", .pink)
        case .throttleVoltageV: ("油门电压", "V", 2, "gauge.with.needle", .green)
        case .throttlePercent: ("转把开度", "%", 1, "dial.medium", .green)
        case .controllerSupplyVoltageV: ("控制器供电", "V", 1, "bolt.fill", .blue)
        case .controllerSpeedKmh: ("控制器速度", "km/h", 1, "speedometer", .blue)
        case .phaseCurrentSingleA: ("相线电流", "A", 1, "waveform", .orange)
        case .phaseCurrentPeakA: ("峰值相电流", "A", 1, "waveform", .orange)
        case .phaseCurrentRmsA: ("相电流有效值", "A", 1, "waveform", .teal)
        case .phaseCurrentA: ("A 相电流", "A", 1, "waveform", .orange)
        case .phaseCurrentC: ("C 相电流", "A", 1, "waveform", .teal)
        case .weakeningCurrentA: ("弱磁电流", "A", 1, "waveform", .purple)
        }
    }

    static let battery: [Self] = [
        .capacityAh, .remainingAh, .soc, .powerW, .voltageV, .currentA,
        .cellDeltaMv, .batteryTemperatureC, .balanceTemperatureC, .highCellV, .lowCellV, .averageCellV
    ]
    static let extraBattery: [Self] = [.batteryMosC, .soh, .cycleCount]
    static let dashboardDefaults: [Self] = [
        .voltageV, .currentA, .powerW, .cellDeltaMv, .batteryTemperatureC,
        .balanceTemperatureC, .highCellV, .lowCellV, .averageCellV
    ]
    static let phases: [Self] = [
        .phaseCurrentSingleA, .phaseCurrentPeakA, .phaseCurrentRmsA, .phaseCurrentA, .phaseCurrentC, .weakeningCurrentA
    ]

    func number(_ reading: Reading?) -> Double? {
        reading?.measurement(rawValue)
    }

    func formatted(_ number: Double?) -> String {
        guard let number, number.isFinite else { return "--" }
        return number.formatted(.number.grouping(.never).precision(.fractionLength(style.digits)))
    }

    static func electrical(profile: String, reading: Reading?) -> [Self] {
        var items: [Self] = [.busVoltageV, .busCurrentA, .controllerPowerW, .motorRpm]
        if reading?.values["controllerTemperatureC"] != nil || (profile == "apt" && reading?.values["mosTemperatureC"] == nil) {
            items.append(.controllerTemperatureC)
            if reading?.values["mosTemperatureC"] != nil { items.append(.mosTemperatureC) }
        } else { items.append(.mosTemperatureC) }
        items.append(.motorTemperatureC)
        if profile == "apt" || reading?.values["throttleVoltageV"] != nil { items.append(.throttleVoltageV) }
        items += [Self.throttlePercent, .controllerSupplyVoltageV, .controllerSpeedKmh].filter { $0.number(reading) != nil }
        return items
    }

    static func phaseItems(profile: String, reading: Reading?) -> [Self] {
        let available = phases.filter { $0.number(reading) != nil }
        if !available.isEmpty { return available }
        switch profile {
        case "apt": return [.phaseCurrentPeakA]
        case "yuanqu": return [.phaseCurrentPeakA, .phaseCurrentRmsA, .phaseCurrentA, .phaseCurrentC]
        default: return [.phaseCurrentSingleA]
        }
    }
}
