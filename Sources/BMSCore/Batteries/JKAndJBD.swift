import Foundation

final class JKBattery: BatteryWire {
    private func command(_ id: UInt8) -> [UInt8] {
        BatteryBytes.additive([0xaa, 0x55, 0x90, 0xeb, id] + Array(repeating: 0, count: 14))
    }
    var setup: [[UInt8]] { [command(0x97), command(0x96)] }
    var requests: [[UInt8]] { [command(0x96)] }

    func decode(_ f: BatteryBytes) -> Reading? {
        if f[4] == 1 {
            let capacity = Double(f.le32(130)) / 1000
            return capacity > 0 && capacity < 2000 ? Reading(values: ["nominalCapacityAh": capacity]) : nil
        }
        guard f[4] == 2 else { return nil }
        let mask = f.le32(70)
        let active = (0..<32).filter { mask == 0 || mask & (1 << $0) != 0 }
        let voltages = active.map { Double(f.le(6 + $0 * 2)) / 1000 }.filter { $0 > 0 }
        let cells = voltages.filter { (0.5...6).contains($0) }
        let voltage = Double(f.le32(150)) / 1000
        let current = -Double(f.signedLE32(158)) / 1000
        guard cells.count >= 4, voltages.count - cells.count <= 2, (5...1000).contains(voltage),
              abs(current) < 5000, f[173] <= 100 else {
            let floats = (0..<24).map { Double(Float(bitPattern: UInt32(f.le32(6 + $0 * 4)))) }
            let old = floats.filter { (0.5...6).contains($0) }
            guard old.count >= 4, old.first == floats.first else { return nil }
            return Reading(values: ["voltageV": old.reduce(0, +), "runtimeSeconds": Double(f.le32(286)),
                                    "balanceState": f[220] == 0 ? 0 : 1], cells: old)
        }
        var reading = Reading(values: ["voltageV": voltage, "currentA": current, "soc": Double(f[173]),
            "remainingAh": Double(f.le32(174)) / 1000, "capacityAh": Double(f.le32(178)) / 1000,
            "runtimeSeconds": Double(f.le32(194))], cells: cells)
        reading.values["soh"] = Double(f[190]).batteryRange(0...100)
        reading.temperatures = [162, 164, 254, 256, 258].compactMap { (Double(f.signedLE($0)) / 10).batteryRange(-60...150) }
        reading.values["balanceTemperatureC"] = reading.temperatures.dropFirst().first
        reading.values["mosTemperatureC"] = (Double(f.signedLE(144)) / 10).batteryRange(-60...150)
        reading.batterySwitches(charge: f[198] != 0, discharge: f[199] != 0, balance: f[172] != 0)
        return reading
    }
}

final class JBDBattery: BatteryWire {
    let requests: [[UInt8]] = [[0xdd, 0xa5, 3, 0, 0xff, 0xfd, 0x77], [0xdd, 0xa5, 4, 0, 0xff, 0xfc, 0x77]]
    private(set) var notice: String?
    private let alarmLabels = ["单体过压", "单体欠压", "总压过压", "总压欠压", "充电高温", "充电低温", "放电高温", "放电低温",
                               "充电过流", "放电过流", "短路保护", "采集芯片异常", "MOS 软件锁定", "充电 MOS 击穿", "放电 MOS 击穿", "PCB 高温"]

    func decode(_ f: BatteryBytes) -> Reading? {
        guard f[2] == 0 else {
            notice = "嘉佰达拒绝读取，请确认模块是否需要厂商授权。"
            return nil
        }
        notice = nil
        let data = f.slice(4..<(f.count - 3))
        if f[1] == 4 { return Reading(cells: data.cells(0, data.count / 2)) }
        guard data.count >= 23, data[19] <= 100 else { return nil }
        let voltage = Double(data.be(0)) / 100
        let ntcCount = data[22]
        let humidityOffset = 23 + ntcCount * 2
        guard (5...1000).contains(voltage), humidityOffset <= data.count else { return nil }
        let mos = data[20]
        let scale = mos & 0x80 != 0 || (humidityOffset < data.count && data[humidityOffset] == 136) ? 10.0 : 100.0
        let cycles = data.be(8)
        var reading = Reading(values: ["voltageV": voltage, "currentA": -Double(data.signedBE(2)) / scale,
            "soc": Double(data[19]), "cycleCount": Double(cycles)])
        let capacity = Double(data.be(6)) / scale
        reading.values["capacityAh"] = capacity.batteryRange(0.01...5000)
        reading.values["remainingAh"] = (Double(data.be(4)) / scale).batteryRange(0...5000)
        if humidityOffset + 5 <= data.count, capacity > 0 {
            let full = Double(data.be(humidityOffset + 3)) / scale
            if full > 0 && full <= 5000 { reading.values["soh"] = cycles <= 100 ? 100 : min(100, floor(full / capacity * 100)) }
        }
        reading.temperatures = (0..<ntcCount).compactMap { (Double(data.be(23 + $0 * 2) - 2731) / 10).batteryRange(-60...150) }
        reading.values["balanceTemperatureC"] = reading.temperatures.dropFirst().first
        reading.batterySwitches(charge: mos & 1 != 0, discharge: mos & 2 != 0, balance: data.be32(12) != 0)
        let alarm = data.be(16)
        reading.text["alarms"] = alarmLabels.enumerated().compactMap { alarm & (1 << $0.offset) == 0 ? nil : $0.element }.joined(separator: "、")
        return reading
    }
}
