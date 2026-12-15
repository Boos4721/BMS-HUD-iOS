import Foundation

final class FengruiMeter: BatteryWire {
    let setup = [Array("stop".utf8), Array("start".utf8)]
    let requests = [BatteryBytes.read(0x55, 0, 37)]
    func decode(_ f: BatteryBytes) -> Reading? {
        func register(_ index: Int) -> Double { Double(f.be(3 + index * 2)) }
        var result = Reading(values: ["soc": min(register(0), 100), "cycleCount": register(7), "currentA": register(9) / 100])
        result.values["voltageV"] = (register(1) / 100).batteryRange(5...220)
        result.values["temperatureC"] = (register(2) / 100).batteryRange(-80...200)
        result.values["seriesCount"] = register(3).batteryRange(1...64)
        result.batteryCapacity(register(4) / 100)
        return result
    }
}

final class LuxingMeter: BatteryWire {
    let requests = [BatteryBytes.read(1, 0x0ffc, 0x36), BatteryBytes.read(1, 0x1038, 0x30)]
    private var charging = false
    func decode(_ f: BatteryBytes) -> Reading? {
        if f[2] == 0x60 {
            if f[94] <= 1 { charging = f[94] == 1 }
            return Reading(values: ["cycleCount": Double(f.le(3))])
        }
        let count = min(30, f[3])
        let sign = charging ? -1.0 : 1.0
        var result = Reading(values: ["currentA": abs(Double(f.signedLE32(29))) / 100 * sign,
            "powerW": abs(Double(f.signedLE(23))) * sign, "seriesCount": Double(count)], cells: f.cells(33, count, little: true))
        result.values["voltageV"] = (Double(f.signedLE32(25)) / 1000).batteryRange(5...300)
        result.values["soc"] = Double(f[109]).batteryRange(0...100)
        result.values["temperatureC"] = (Double(Int8(bitPattern: f.bytes[21])) - 40).batteryRange(-80...200)
        result.batteryCapacity([105, 107].compactMap { (Double(f.le($0)) / 10).batteryRange(0.1...5000) }.first)
        return result
    }
}

final class LanbaoMeter: BatteryWire {
    private let digits: [UInt8]
    private var staticReceived = false
    private var packs: [Int] = []
    private var counts: [Int: Int] = [:]
    private var voltages: [Int: [Double]] = [:]
    private(set) var notice: String?

    init(code: String) {
        digits = code.utf8.compactMap { (48...57).contains($0) ? $0 - 48 : nil }
        if digits.count != 6 || code.utf8.count != 6 { notice = "请设置蓝宝六位数字匹配码" }
    }

    private func read(_ table: Int, _ address: Int, _ count: Int) -> [UInt8] {
        var bytes: [UInt8] = [0xfa, 0x50, 0x28, 0xa0, 0x15, 0, 9]
        bytes += digits
        bytes += [UInt8(table), UInt8(address), UInt8(count)]
        let crc = BatteryBytes.crc(bytes, polynomial: 0xc328)
        return bytes + [UInt8(crc >> 8), UInt8(truncatingIfNeeded: crc), 0xe5]
    }

    var setup: [[UInt8]] { notice == nil ? [read(2, 0, 134)] : [] }
    var requests: [[UInt8]] {
        guard notice == nil else { return [] }
        var commands = [read(1, 0, 98)]
        if !staticReceived { commands.append(read(2, 0, 134)) }
        for pack in packs {
            if let count = counts[pack] { commands.append(read(pack, 1, count * 2)) }
            else { commands.append(read(pack, 0, 1)) }
        }
        return commands
    }

    func decode(_ f: BatteryBytes) -> Reading? {
        if f.count == 17 {
            let reason = f[13] == 0x12 ? "蓝宝匹配码错误" : String(format: "蓝宝读取异常 0x%02X", f[13])
            if f[13] == 0x12 { notice = reason }
            return Reading(text: ["alarms": reason])
        }
        guard f.count >= 19, f[15] == f.count - 19 else { return nil }
        let table = f[13], offset = f[14], data = f.slice(16..<(f.count - 3))
        if table == 2 && offset == 0 && data.count >= 59 {
            staticReceived = true
            return Reading(values: ["capacityAh": Double(data.be32(48)) / 1000, "seriesCount": Double(data[47]),
                                    "cycleCount": Double(data.be(57))])
        }
        if packs.contains(table) {
            if offset == 0 && data.count >= 1 && data[0] > 0 {
                counts[table] = min(data[0], 64)
                return nil
            }
            guard offset == 1, data.count >= 2 else { return nil }
            voltages[table] = data.cells(0, data.count / 2)
            return Reading(cells: Array(packs.flatMap { voltages[$0] ?? [] }.prefix(64)))
        }
        guard table == 1, offset == 0, data.count >= 45 else { return nil }
        let flags = data.be(43)
        packs = [3, 4].filter { flags & (1 << ($0 - 1)) != 0 }
        counts = counts.filter { packs.contains($0.key) }
        voltages = voltages.filter { packs.contains($0.key) }
        let state = data.be32(8), power = data.signedBE32(19)
        let raw = Double(data.signedBE32(2)) / 100
        let current: Double
        if power != 0 { current = power < 0 ? abs(raw) : -abs(raw) }
        else if state & 4 != 0 { current = abs(raw) }
        else if state & 2 != 0 { current = -abs(raw) }
        else { current = -raw }
        var result = Reading(values: ["currentA": current, "powerW": -Double(power), "soc": min(100, Double(data.be(6)) / 10),
            "remainingAh": Double(data.be32(15)) / 100000, "remainingMileageKm": Double(data.be(37))])
        result.values["voltageV"] = (Double(data.be(0)) / 100).batteryRange(5...300)
        result.values["temperatureC"] = Double(Int8(bitPattern: data.bytes[14])).batteryRange(-80...200)
        if data.count >= 88 {
            result.values["highCellV"] = Double(data.be(82)) / 1000
            result.values["lowCellV"] = Double(data.be(84)) / 1000
            result.values["deltaV"] = Double(data.be(86)) / 1000
        }
        return result
    }
}
