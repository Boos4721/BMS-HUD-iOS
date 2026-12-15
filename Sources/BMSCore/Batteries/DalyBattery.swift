import Foundation

final class DalyBattery: BatteryWire {
    private enum Version { case detecting, a5, d2, p81 }
    private var version = Version.detecting
    private var cellLimit = 64
    private var tempLimit = 8
    private var cells = [Int: Double]()
    private var sensors = [Int: Double]()

    var requests: [[UInt8]] {
        var result: [[UInt8]] = []
        if version == .detecting || version == .p81 {
            result += [BatteryBytes.read(0x81, 0, 64, reverseCRC: true),
                       BatteryBytes.read(0x81, 0x41, 62, reverseCRC: true),
                       BatteryBytes.read(0x81, 0x100, 81, reverseCRC: true)]
        }
        if version == .detecting || version == .d2 { result.append(BatteryBytes.read(0xd2, 0, 62, reverseCRC: true)) }
        if version == .detecting || version == .a5 {
            for command: UInt8 in [0x90, 0x93, 0x94, 0x95, 0x96] {
                result.append(BatteryBytes.additive([0xa5, 0x80, command, 8] + Array(repeating: 0, count: 8)))
            }
        }
        return result
    }

    func decode(_ f: BatteryBytes) -> Reading? {
        if f[0] == 0xa5 {
            version = .a5
            return a5(f)
        }
        if f[0] == 0xd2 {
            guard f[2] == 124 || f[2] == 160 else { return nil }
            version = .d2
            return pack(f, d2: true)
        }
        version = .p81
        switch f[2] {
        case 128: return pack(f, d2: false)
        case 124:
            func status(_ register: Int) -> Int { f.be(3 + 2 * (register - 0x41)) }
            func temperature(_ raw: Int) -> Double? { raw == 0 ? nil : Double(raw - 40).batteryRange(-60...150) }
            var result = Reading(values: ["remainingAh": Double(status(0x4b)) / 10])
            result.batterySwitches(charge: status(0x52) != 0, discharge: status(0x53) != 0, balance: status(0x4d) != 0)
            result.values["mosTemperatureC"] = temperature(status(0x5a))
            result.values["temperatureC"] = temperature(status(0x43))
            return result
        case 162:
            guard let capacity = [21, 25].compactMap({ (Double(f.be32($0)) / 1000).batteryRange(0.001...100000) }).first else { return nil }
            return Reading(values: ["capacityAh": capacity])
        default: return nil
        }
    }

    private func pack(_ f: BatteryBytes, d2: Bool) -> Reading? {
        let base = d2 ? 83 : 115
        let voltage = Double(f.be(base)) / 10
        let soc = Double(f.be(base + 4)) / 10
        let count = min(f.be(d2 ? 101 : 123), d2 ? 32 : 48)
        guard count > 0, (5...1000).contains(voltage), soc <= 100 else { return nil }
        var reading = Reading(values: ["voltageV": voltage, "currentA": Double(f.be(base + 2) - 30000) / 10, "soc": soc],
                              cells: f.cells(3, count))
        let sensorCount = min(f.be(d2 ? 103 : 125), 8)
        reading.temperatures = (0..<sensorCount).compactMap {
            let raw = f.be(base - 16 + $0 * 2)
            return !d2 && raw == 0 ? nil : Double(raw - 40).batteryRange(-60...150)
        }
        reading.values["balanceTemperatureC"] = reading.temperatures.dropFirst().first
        if d2 {
            reading.values["remainingAh"] = Double(f.be(99)) / 10
            reading.batterySwitches(charge: f.be(109) != 0, discharge: f.be(111) != 0, balance: f.be(107) != 0)
            if f[2] == 160 { reading.values["mosTemperatureC"] = Double(f.be(135) - 40).batteryRange(-60...150) }
        }
        return reading
    }

    private func a5(_ f: BatteryBytes) -> Reading? {
        switch f[2] {
        case 0x90:
            let voltage = Double(f.be(4)) / 10, soc = Double(f.be(10)) / 10
            guard (5...1000).contains(voltage), soc <= 100 else { return nil }
            return Reading(values: ["voltageV": voltage, "currentA": Double(f.be(8) - 30000) / 10, "soc": soc])
        case 0x93:
            var result = Reading(values: ["remainingAh": Double(f.be32(8)) / 1000])
            result.batterySwitches(charge: f[5] != 0, discharge: f[6] != 0)
            return result
        case 0x94:
            cellLimit = f[4] == 0 ? 64 : min(f[4], 64)
            tempLimit = f[5] == 0 ? 8 : min(f[5], 8)
            cells.removeAll()
            sensors.removeAll()
            return nil
        case 0x95:
            let start = max(0, f[4] - 1) * 3
            for i in 0..<3 where start + i < cellLimit {
                cells[start + i] = (Double(f.be(5 + i * 2)) / 1000).batteryRange(0.5...6)
            }
            return Reading(cells: cells.keys.sorted().compactMap { cells[$0] })
        case 0x96:
            let start = max(0, f[4] - 1) * 7
            for i in 0..<7 where start + i < tempLimit && f[5 + i] != 0 {
                sensors[start + i] = Double(f[5 + i] - 40).batteryRange(-60...150)
            }
            let values = sensors.keys.sorted().compactMap { sensors[$0] }
            var reading = Reading(temperatures: values)
            reading.values["balanceTemperatureC"] = values.dropFirst().first
            return reading
        default: return nil
        }
    }
}
