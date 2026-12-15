import Foundation

final class HuajiyuanBattery: BatteryWire {
    private enum Variant { case unknown, lja, ljb, lk8625 }
    private var variant: Variant
    private let baolian = BaolianBattery(commandIDs: [0x1e, 0x09, 0x1f, 0x20])
    private var seriesCount = 0

    init(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if name.hasPrefix("LK8625") { variant = .lk8625 }
        else if name.hasPrefix("LJA") { variant = .lja }
        else if name.hasPrefix("LJB") { variant = .ljb }
        else { variant = .unknown }
    }

    var setup: [[UInt8]] { variant == .lja ? [Array(repeating: 0xff, count: 17)] : [] }
    var requests: [[UInt8]] {
        switch variant {
        case .unknown: return []
        case .lk8625: return baolian.requests
        case .lja: return [readLJA(0x0400, 25), readLJA(0x2800, 32), readLJA(0x2820, 11)]
        case .ljb: return [1, 2, 3].map { [0x7b, UInt8($0), 0, 0x7d] }
        }
    }

    func configure(service: String, notify: [String], write: String) {
        let service = service.lowercased()
        let all = notify.map { $0.lowercased() }
        if service == "00010203-0405-0607-0809-0a0b0c0dffe0" { variant = .lk8625 }
        else if all.contains(where: { $0.hasSuffix("ff03") }) { variant = .lja }
        else if all.contains(where: { $0.hasSuffix("ff01") }) && write.lowercased().hasSuffix("ff02") { variant = .ljb }
    }

    func decode(_ f: BatteryBytes) -> Reading? {
        if variant == .unknown { variant = f[0] == 0x7b ? .ljb : .lja }
        switch variant {
        case .unknown: return nil
        case .lk8625: return baolian.decode(f)
        case .lja: return decodeLJA(f)
        case .ljb: return decodeLJB(f)
        }
    }

    private func readLJA(_ register: Int, _ count: Int) -> [UInt8] {
        var body: [UInt8] = [1, 3, UInt8(register >> 8), UInt8(truncatingIfNeeded: register), UInt8(count >> 8), UInt8(truncatingIfNeeded: count)]
        let checksum = BatteryBytes.crc(body)
        body += [UInt8(truncatingIfNeeded: checksum), UInt8(checksum >> 8)]
        return [0x7d, 0, 8] + body + [0x0d]
    }

    private func decodeLJA(_ f: BatteryBytes) -> Reading? {
        guard f.count >= 9, f[4] == 3 else { return nil }
        let data = f.slice(5..<(f.count - 3))
        guard data.count >= 1, data[0] == data.count - 1 else { return nil }
        let payload = data.slice(1..<data.count)
        switch payload.count {
        case 50:
            let series = payload.be(0)
            if (1...64).contains(series) { seriesCount = series }
            let voltage = Double(payload.be(6)) / 100
            let current = Double(payload.signedBE(8)) / 100
            guard (5...300).contains(voltage), abs(current) <= 3000 else { return nil }
            var reading = Reading(values: ["voltageV": voltage, "currentA": current,
                "mosTemperatureC": (Double(payload.signedBE(12)) / 10).batteryRange(-80...200),
                "soc": (Double(payload.be(22)) / 10).batteryRange(0...100),
                "soh": (Double(payload.be(24)) / 10).batteryRange(0...100),
                "cycleCount": Double(payload.be32(26)), "remainingAh": Double(payload.be32(30)) / 100,
                "capacityAh": Double(payload.be32(34)) / 100, "seriesCount": Double(series)].compactMapValues { $0 })
            reading.temperatures = [payload.signedBE(14), payload.signedBE(16)].compactMap { (Double($0) / 10).batteryRange(-80...200) }
            reading.values["temperatureC"] = reading.temperatures.first
            reading.values["highCellV"] = (Double(payload.be(18)) / 1000).batteryRange(0.5...6)
            reading.values["lowCellV"] = (Double(payload.be(20)) / 1000).batteryRange(0.5...6)
            return reading
        case 64:
            let cells = payload.cells(0, seriesCount > 0 ? seriesCount : 32)
            return Reading(values: ["seriesCount": Double(seriesCount)], cells: cells)
        case 22:
            let values = stride(from: 0, to: min(payload.count - 1, 32), by: 2).compactMap { offset in
                (Double(payload.signedBE(offset)) / 10 - 273.15).batteryRange(-80...200)
            }
            return Reading(values: ["temperatureC": values.first ?? 0], temperatures: values)
        default: return nil
        }
    }

    private func decodeLJB(_ f: BatteryBytes) -> Reading? {
        let data = f.slice(3..<(f.count - 1))
        switch f[1] {
        case 1:
            guard data.count >= 32 else { return nil }
            seriesCount = (1...64).contains(data.be(0)) ? data.be(0) : seriesCount
            let voltage = Double(data.be(2)) / 100
            let current = Double(data.signedBE(10)) / 100
            guard (5...300).contains(voltage), abs(current) <= 3000 else { return nil }
            let remaining = Double(data.be(12)) / 100
            let capacity = Double(data.be(14)) / 100
            let flags = data.be(24), protection = data.be(26)
            let temps = [data.signedBE(4), data.signedBE(6)].compactMap { (Double($0) / 10).batteryRange(-80...200) }
            var reading = Reading(values: ["voltageV": voltage, "currentA": current,
                "mosTemperatureC": (Double(data.signedBE(8)) / 10).batteryRange(-80...200),
                "cycleCount": Double(data.be(20)), "soh": Double(data.be(30)).batteryRange(0...100),
                "seriesCount": Double(seriesCount)].compactMapValues { $0 }, temperatures: temps)
            reading.batteryCapacity(capacity, remaining: remaining)
            reading.batterySwitches(charge: flags & 4 != 0, discharge: flags & 8 != 0)
            if protection != 0 { reading.text["alarms"] = String(format: "华集源保护状态 0x%04X", protection) }
            return reading
        case 2:
            let cells = data.cells(0, seriesCount > 0 ? seriesCount : data.count / 2)
            return Reading(values: ["seriesCount": Double(seriesCount)], cells: cells)
        case 3:
            let values = stride(from: 0, to: data.count - 1, by: 2).compactMap { (Double(data.be($0)) / 10 - 273.1).batteryRange(-80...200) }
            return Reading(values: ["temperatureC": values.first ?? 0], temperatures: values)
        default: return nil
        }
    }
}
