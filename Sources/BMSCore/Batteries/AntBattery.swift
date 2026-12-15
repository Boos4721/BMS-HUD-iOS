import Foundation

final class AntBattery: BatteryWire {
    private let v2Only: Bool
    private var legacy: Bool?
    init(v2Only: Bool) { self.v2Only = v2Only }

    var requests: [[UInt8]] {
        let query: [UInt8] = [0x7e, 0xa1, 1, 0, 0, 0xbe, 0x18, 0x55, 0xaa, 0x55]
        let old: [UInt8] = [0xdb, 0xdb, 0, 0, 0, 0]
        if v2Only || legacy == false { return [query] }
        return legacy == true ? [old] : [query, old]
    }

    func decode(_ frame: BatteryBytes) -> Reading? {
        let old = frame[0] == 0xaa
        let reading = old ? parseLegacy(frame) : parseQuery(frame)
        if reading != nil { legacy = old }
        return reading
    }

    private func parseLegacy(_ f: BatteryBytes) -> Reading? {
        let count = f[123]
        let cells = f.cells(6, count == 0 ? 32 : min(count, 32))
        let voltage = Double(f.be(4)) / 10
        let total = cells.reduce(0, +)
        let current = Double(f.signedBE(72)) / 10
        guard cells.count >= (count == 0 ? 4 : min(count, 4)), (5...1000).contains(voltage),
              abs(voltage - total) <= max(total, 1) * 0.4, f[74] <= 100 else { return nil }
        var reading = Reading(values: ["voltageV": voltage, "currentA": current, "soc": Double(f[74]),
            "runtimeSeconds": Double(f.be32(87))], cells: cells)
        reading.temperatures = (0..<4).compactMap { Double(f.signedBE(95 + $0 * 2)).batteryRange(-60...150) }
        reading.values["mosTemperatureC"] = Double(f.signedBE(91)).batteryRange(-60...150)
        reading.values["balanceTemperatureC"] = Double(f.signedBE(93)).batteryRange(-60...150)
        reading.batterySwitches(charge: f[103] != 0, discharge: f[104] != 0, balance: f[105] != 0)
        setCapacity(&reading, f.be32(75), f.be32(79))
        return reading
    }

    private func setCapacity(_ reading: inout Reading, _ capacity: Int, _ remaining: Int) {
        let rated = Double(capacity) / 1_000_000
        guard rated > 0, rated <= 20_000 else { return }
        reading.values["capacityAh"] = rated
        reading.values["remainingAh"] = (Double(remaining) / 1_000_000).batteryRange(0...max(rated * 1.25, rated + 5))
    }

    private func parseQuery(_ f: BatteryBytes) -> Reading? {
        guard f.count >= 100, f[8] <= 16, (1...64).contains(f[9]) else { return nil }
        let firstSensor = 34 + f[9] * 2
        let base = firstSensor + f[8] * 2
        let end = f.count - 4
        guard base + 10 <= end, f.le(base + 8) <= 100 else { return nil }
        let rawCells = (0..<f[9]).map { f.le(34 + $0 * 2) }
        var best = -Double.infinity
        var reading = Reading()
        var standard = false
        // Some boards store status bits above the cell voltage. Cross-check all layouts against pack voltage.
        for (maskIndex, mask) in [0xffff, 0x1fff, 0x0fff].enumerated() {
            let decoded = rawCells.map { Double($0 & mask) / 1000 }
            let cells = decoded.filter { (0.5...6).contains($0) }
            guard cells.count >= min(4, rawCells.count) else { continue }
            let invalid = decoded.filter { $0 != 0 }.count - cells.count
            let total = cells.reduce(0, +)
            for (index, scale) in [0.01, 0.1, 1.0].enumerated() {
                let voltage = Double(f.le(base + 4)) * scale
                let error = abs(voltage - total) / max(total, 1)
                let score = Double(cells.count * 20 - invalid * 12 - maskIndex - index) - error * 100
                guard (5...1000).contains(voltage), error <= 0.4, score > best else { continue }
                best = score
                reading.cells = cells
                reading.values["voltageV"] = voltage
                standard = index == 0 && maskIndex == 0
            }
        }
        guard let voltage = reading.values["voltageV"] else { return nil }
        reading.temperatures = (0..<f[8]).compactMap { Double(f.signedLE(firstSensor + $0 * 2)).batteryRange(-60...150) }
        reading.values["mosTemperatureC"] = Double(f.signedLE(base)).batteryRange(-60...150)
        reading.values["balanceTemperatureC"] = Double(f.signedLE(base + 2)).batteryRange(-60...150)
        reading.values["soc"] = Double(f.le(base + 8))
        let raw = Double(f.signedLE(base + 6))
        var current = raw / 10
        if base + 16 <= end {
            reading.values["soh"] = Double(f.le(base + 10)).batteryRange(0...100)
            reading.batterySwitches(charge: f[base + 13] != 0, discharge: f[base + 12] != 0, balance: f.le(base + 14) != 0)
        }
        if base + 36 <= end {
            setCapacity(&reading, f.le32(base + 16), f.le32(base + 20))
            reading.values["totalCycleCapacityAh"] = Double(f.le32(base + 24)) / 1000
            reading.values["runtimeSeconds"] = Double(f.le32(base + 32))
            let power = abs(Double(f.signedLE32(base + 28)))
            if !standard && (5...2_000_000).contains(power) {
                for candidate in [raw / 100, raw / 1000] where abs(abs(voltage * candidate) - power) < abs(abs(voltage * current) - power) {
                    current = candidate
                }
            }
        }
        reading.values["currentA"] = current
        return reading
    }
}
