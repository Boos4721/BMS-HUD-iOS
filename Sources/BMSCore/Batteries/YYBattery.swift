import Foundation

final class YYBattery: BatteryWire {
    private var slave: UInt8?
    private var variantB: Bool?
    private var count = 0
    private var cells: [Double] = []
    private var hasMos = true
    private var hasBalanceSensor = true
    var requests: [[UInt8]] {
        let address = slave ?? 1
        let probe = BatteryBytes.read(address, 0x3f, 4)
        switch variantB {
        case true: return [probe, BatteryBytes.read(address, 1, 79), BatteryBytes.read(address, 0x50, 80)]
        case false: return [probe, BatteryBytes.read(address, 1, 47), BatteryBytes.read(address, 0x30, 42), BatteryBytes.read(address, 0x5a, 22)]
        case nil: return slave == nil ? [BatteryBytes.read(0, 0, 1), probe] : [probe]
        }
    }

    func decode(_ frame: BatteryBytes) -> Reading? {
        let address = frame.bytes[0]
        guard (1...247).contains(address) else { return nil }
        let data = frame.slice(3..<(frame.count - 2))
        if data.count == 2 {
            guard frame[2] == 2 else { return nil }
            let discoveredAddress = data[0] == 0 ? data[1] : data[0]
            guard discoveredAddress == frame[0], (1...247).contains(discoveredAddress) else { return nil }
            let resolvedAddress = UInt8(discoveredAddress)
            if resolvedAddress != slave { variantB = nil; cells = []; count = 0 }
            slave = resolvedAddress
            return nil
        }
        if address != slave {
            variantB = nil
            slave = address
        }
        if data.count == 8 {
            let isB = data.le32(0) == 0x4d444253
            if isB != variantB {
                cells = []
                count = 0
                hasMos = true
                hasBalanceSensor = true
                variantB = isB
            }
            return nil
        }
        guard let variantB else { return nil }
        return variantB ? decodeB(data) : decodeA(data)
    }

    private func decodeA(_ data: BatteryBytes) -> Reading? {
        var result = Reading()
        switch data.count {
        case 94:
            count = min(data[12], 25)
            cells = data.cells(44, min(count, 18))
            result.values["runtimeSeconds"] = Double(data.wordSwap(18))
            result.values["voltageV"] = (Double(data.wordSwap(22)) / 1000).batteryRange(5...1000)
            result.values["currentA"] = Double(data.signedBE(26)) / 100
            result.values["soc"] = (Double(data.be(38)) * 0.4).batteryRange(0...100)
            result.batteryCapacity(capacity(rated: data.be(42), actual: data.be(40)))
            result.temperatures = [81, 80, 83, 82].prefix(data[13]).compactMap { temperature(data[$0]) }
            result.cells = cells
        case 84:
            result.cells = cells + data.cells(40, max(0, count - 18))
            result.values["powerW"] = Double(data.signedBE(72))
            result.values["soc"] = Double(data[80]).batteryRange(0...100)
            result.batterySwitches(charge: data[38] & 0x10 != 0, discharge: data[38] & 1 != 0)
            result.text["alarms"] = alarms(data.be(36))
        case 44: result.batterySwitches(balance: data.wordSwap(40) != 0)
        default: return nil
        }
        return result
    }

    private func decodeB(_ data: BatteryBytes) -> Reading? {
        if data.count == 158 {
            let voltage = Double(data.le32(150)) / 1000
            guard (5...1000).contains(voltage) else { return nil }
            count = min(data[148], 25)
            hasMos = data[104] > 0
            hasBalanceSensor = data[105] > 0
            return Reading(values: ["voltageV": voltage, "currentA": Double(data.signedLE(154)) / 100,
                                    "runtimeSeconds": Double(data.le32(140))])
        }
        guard data.count == 160 else { return nil }
        var result = Reading(values: ["powerW": Double(data.signedLE(0))], cells: data.cells(2, count == 0 ? 25 : count, little: true))
        let raw = Double(Int8(bitPattern: data.bytes[80]))
        result.values["soc"] = ((raw * 2.5).rounded(.towardZero) * 0.4).batteryRange(0...100)
        result.batteryCapacity(capacity(rated: data.le(76), actual: data.le(78)))
        result.temperatures = (66...73).compactMap { temperature(data[$0]) }
        if hasMos { result.values["mosTemperatureC"] = temperature(data[64]) }
        if hasBalanceSensor { result.values["balanceTemperatureC"] = temperature(data[65]) }
        let flags = data.le32(144)
        result.batterySwitches(charge: flags & 2 != 0, discharge: flags & 1 != 0, balance: data.le32(118) != 0)
        result.text["alarms"] = alarms(data.le32(152))
        return result
    }

    private func temperature(_ raw: Int) -> Double? {
        raw == 0 || raw == 166 ? nil : Double(raw - 40).batteryRange(-60...150)
    }
    private func capacity(rated: Int, actual: Int) -> Double? {
        [rated, actual].first { (1..<50000).contains($0) }.map { Double($0) / 10 }
    }
    private func alarms(_ mask: Int) -> String {
        (0..<32).filter { mask & (1 << $0) != 0 }.map { "彦阳告警 bit\($0)" }.joined(separator: "、")
    }
}
