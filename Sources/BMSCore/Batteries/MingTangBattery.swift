import Foundation

final class MingTangBattery: BatteryWire {
    let requests = [Array("stateread".utf8)]
    private var pending: [UInt8] = []

    func ingest(_ bytes: [UInt8]) -> [Reading] {
        pending += bytes
        guard pending.count <= 8192 else { pending = Array(pending.suffix(8192)) ; return [] }
        var output: [Reading] = []
        while let frame = completeFrame() {
            if let decoded = decode(BatteryBytes(frame))?.completeBatteryReading() { output.append(decoded) }
        }
        return output
    }

    func decode(_ f: BatteryBytes) -> Reading? {
        let offset: Int
        if f[0] == 0xd1 { offset = 1 }
        else if f.count >= 10, f[0] == 0xe1, f[1] == 0x11, f[2] == 0, f[3] == 2,
                f.be(4) + 1 == f.count { offset = 6 }
        else { return nil }
        var fields: [Int: BatteryBytes] = [:]
        var index = offset
        while index < f.count {
            guard index + 3 <= f.count else { return nil }
            let key = f.be(index), count = f[index + 2]
            index += 3
            guard index + count <= f.count else { return nil }
            fields[key] = f.slice(index..<(index + count))
            index += count
        }
        let type = f[0] == 0xd1 ? 1 : 2
        func unsigned(_ tag: Int) -> Int? {
            guard let value = fields[tag] else { return nil }
            switch value.count {
            case 1: return value[0]
            case 2: return value.be(0)
            case 4: return value.be32(0)
            default: return nil
            }
        }
        func signed(_ tag: Int) -> Int? {
            guard let value = fields[tag] else { return nil }
            switch value.count {
            case 1: return value[0] >= 128 ? value[0] - 256 : value[0]
            case 2: return value.signedBE(0)
            case 4: return value.signedBE32(0)
            default: return nil
            }
        }
        func signMagnitude(_ tag: Int) -> Int? {
            guard let value = fields[tag], (1...4).contains(value.count) else { return nil }
            let bits = value.count * 8
            let raw = value.count == 1 ? value[0] : value.count == 2 ? value.be(0) : value.be32(0)
            let sign = bits == 32 ? 0x80000000 : 1 << (bits - 1)
            let magnitude = bits == 32 ? raw & 0x7fffffff : raw & (sign - 1)
            return raw & sign != 0 ? -magnitude : magnitude
        }
        var result = Reading()
        if type == 1 {
            result.values["voltageV"] = (Double(signMagnitude(0x0003) ?? 0) / 100).batteryRange(5...1000)
            let charge = currentMagnitude(0x0004, fields[0x0004], scale: 0.01)
            let discharge = currentMagnitude(0x0005, fields[0x0005], scale: 0.01)
            result.values["currentA"] = combine(charge, discharge)
            result.values["temperatureC"] = temperature(signMagnitude(0x000e))
            result.values["mosTemperatureC"] = temperature(signMagnitude(0x000f))
            let capacityField = fields[0x0010]
            let scale = (capacityField?.count ?? 0) >= 4 ? 0.001 : 0.01
            result.batteryCapacity(unsigned(0x0010).map { Double($0) * scale })
            result.values["soc"] = Double(unsigned(0x0012) ?? 0).batteryRange(0...100)
            let capacity = result.values["capacityAh"]
            if let capacity, let soc = result.values["soc"] { result.values["remainingAh"] = capacity * soc / 100 }
        } else {
            let count = min(Int(unsigned(3) ?? 0), 64)
            if let data = fields[4] { result.cells = data.cells(0, min(count == 0 ? data.count / 2 : count, data.count / 2)) }
            let cellsSum = result.cells.reduce(0, +)
            let raw = signed(0x000a)
            if let raw {
                let candidates = [0.01, 0.1, 0.001].map { Double(raw) * $0 }.filter { (5...1000).contains($0) }
                result.values["voltageV"] = candidates.min(by: { abs($0 - cellsSum) < abs($1 - cellsSum) }) ?? candidates.first
            }
            let charge = currentMagnitude(0x000d, fields[0x000d], scale: 0.001)
            let discharge = currentMagnitude(0x000f, fields[0x000f], scale: 0.001)
            result.values["currentA"] = combine(charge, discharge)
            result.values["soc"] = Double(unsigned(0x0026) ?? 0).batteryRange(0...100)
            result.batteryCapacity(unsigned(0x0024).map { Double($0) / 1000 }, remaining: unsigned(0x0025).map { Double($0) / 1000 })
            result.temperatures = [0x1c, 0x1d, 0x1e, 0x1f].compactMap { tag in temperature(signed(tag)) }
            result.values["mosTemperatureC"] = temperature(signed(0x1b))
            if let warning = unsigned(0xaa), warning != 0 { result.text["alarms"] = String(format: "明唐告警 0x%llX", warning) }
            result.batterySwitches(balance: (unsigned(0x18) ?? 0) != 0)
        }
        return result.completeBatteryReading()
    }

    private func completeFrame() -> [UInt8]? {
        if pending.first == 0xd1 {
            let marker: [UInt8] = [0x5b, 0x45, 0x4e, 0x44, 0x5d]
            guard let end = pending.indices.first(where: { index in
                index + marker.count <= pending.count && Array(pending[index..<(index + marker.count)]) == marker
            }) else { return nil }
            let frame = Array(pending[..<end])
            pending.removeFirst(end + marker.count)
            return frame
        }
        guard let start = pending.firstIndex(where: { $0 == 0xe1 }) else {
            if pending.count > 8192 { pending.removeFirst(pending.count - 8192) }
            return nil
        }
        if start > 0 { pending.removeFirst(start) }
        if pending.first == 0xe1 {
                guard pending.count >= 6 else { return nil }
                let count = Int(pending[4]) << 8 | Int(pending[5])
                guard (10...8192).contains(count + 1) else { pending.removeFirst(); return nil }
                guard pending.count >= count + 1 else { return nil }
            let frame = Array(pending[..<(count + 1)])
            pending.removeFirst(count + 1)
            return frame
        }
        pending.removeAll()
        return nil
    }

    private func currentMagnitude(_ tag: Int, _ field: BatteryBytes?, scale: Double) -> Double? {
        guard let field, field.count > 0 else { return nil }
        let raw: Int
        switch field.count {
        case 1: raw = field.bytes[0] >= 128 ? Int(field.bytes[0]) - 256 : Int(field.bytes[0])
        case 2: raw = field.signedBE(0)
        case 4: raw = field.signedBE32(0)
        default: return nil
        }
        return abs(Double(raw) * (field.count >= 4 ? 0.001 : scale))
    }
    private func combine(_ charge: Double?, _ discharge: Double?) -> Double? {
        guard charge != nil || discharge != nil else { return nil }
        return (discharge ?? 0) - (charge ?? 0)
    }
    private func temperature(_ raw: Int?) -> Double? {
        guard let raw else { return nil }
        let value = (-8000...20000).contains(raw) ? Double(raw) * 0.01 : Double(raw)
        return value.batteryRange(-80...200)
    }
}

private extension Array {
    func also(_ action: () -> Void) -> Self { action(); return self }
}
