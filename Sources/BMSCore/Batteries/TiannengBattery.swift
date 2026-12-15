import Foundation

final class TiannengBattery: BatteryWire {
    private var address: UInt8?
    private var sequence = 0
    var requests: [[UInt8]] {
        if let address {
            return [Self.read(address, 0x0095, 0x0030), Self.read(address, 0x0039, 0x0004)]
        }
        return [Self.read(1, 0x0095, 0x0030), Self.read(0xfe, 0x0095, 0x0030)]
    }
    func poll() -> [[UInt8]] {
        let commands = requests
        defer { sequence = (sequence + 1) % commands.count }
        return [commands[sequence % commands.count]]
    }

    func decode(_ f: BatteryBytes) -> Reading? {
        address = UInt8(f[0])
        let data = f.slice(11..<(11 + f[10]))
        if f.be(2) == 0x0039 && f.be(4) == 4 {
            guard data.count >= 8 else { return nil }
            return Reading(values: ["remainingAh": Double(data.be(0)) / 100,
                "capacityAh": Double(data.be(2)) / 100, "nominalCapacityAh": Double(data.be(4)) / 100,
                "cycleCount": Double(data.be(6))])
        }
        guard f.be(2) == 0x0095 && f.be(4) == 0x0030, data.count >= 96 else { return nil }
        let status = data.be(0)
        let rawCurrent = Double(data.signedBE(2)) / 100
        let current = bit(status, 12) ? abs(rawCurrent) : bit(status, 14) ? -abs(rawCurrent) : rawCurrent
        let cellCount = min(data.be(16), 24)
        let tempCount = min(data.be(18), 8)
        let cellData = BatteryBytes(Array(data.bytes[20..<60]) + Array(data.bytes[88..<96]))
        let temps = (0..<tempCount).compactMap { ((Double(cellTemp(data, 60 + $0 * 2)) - 2731) / 10).batteryRange(-80...200) }
        let voltage = Double(data.be(14)) / 100
        var result = Reading(values: ["voltageV": voltage, "currentA": current,
            "soc": Double(data.be(4)).batteryRange(0...100), "soh": Double(data.be(6)).batteryRange(0...100),
            "seriesCount": Double(cellCount), "balanceState": bit(status, 10) ? 1 : 0,
            "chargeMosState": bit(status, 15) ? 1 : 0, "dischargeMosState": bit(status, 13) ? 1 : 0].compactMapValues { $0 },
            cells: cellData.cells(0, cellCount))
        result.temperatures = temps
        let alarm = data.be(12), fault = data.be(8), auxiliary = data.be(80)
        var labels = [String]()
        let alarms = ["电芯0V告警", "电芯压差过大", "环境温度过低", "环境温度过高", "MOS高温保护", "短路保护", "放电过流", "充电过流",
                      "放电温度过低", "放电温度过高", "充电温度过低", "充电温度过高", "电池包欠压", "电池包过压", "单体欠压", "单体过压"]
        for (index, label) in alarms.enumerated() where bit(alarm, index) { labels.append(label) }
        let faults = [9: "充电握手失败", 10: "电池电压过低", 11: "放电MOS失效", 12: "充电MOS失效", 13: "NTC失效", 14: "电芯压差过大故障", 15: "AFE失效"]
        for (index, label) in faults where bit(fault, index) { labels.append(label) }
        if bit(auxiliary, 15) { labels.append("低SOC") }
        if bit(auxiliary, 14) { labels.append("均衡高温保护") }
        if !labels.isEmpty { result.text["alarms"] = labels.joined(separator: "、") }
        return result
    }

    private func cellTemp(_ data: BatteryBytes, _ index: Int) -> Int { data.signedBE(index) }
    private func bit(_ value: Int, _ stringIndex: Int) -> Bool {
        let shift = 15 - stringIndex
        return shift >= 0 && value & (1 << shift) != 0
    }

    private static func read(_ address: UInt8, _ register: UInt16, _ count: UInt16) -> [UInt8] {
        let request: [UInt8] = [address, 3, UInt8(register >> 8), UInt8(truncatingIfNeeded: register),
                                UInt8(count >> 8), UInt8(truncatingIfNeeded: count)]
        let crc = BatteryBytes.crc(request)
        return request + [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)]
    }
}
