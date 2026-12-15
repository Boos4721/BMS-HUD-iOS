import Foundation

/// Decoders validate the frame and payload sizes before reading fields.
struct BatteryBytes {
    let bytes: [UInt8]
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var count: Int { bytes.count }
    subscript(_ index: Int) -> Int { Int(bytes[index]) }
    func be(_ i: Int) -> Int { self[i] << 8 | self[i + 1] }
    func le(_ i: Int) -> Int { self[i] | self[i + 1] << 8 }
    func be32(_ i: Int) -> Int { be(i) << 16 | be(i + 2) }
    func le32(_ i: Int) -> Int { le(i + 2) << 16 | le(i) }
    func wordSwap(_ i: Int) -> Int { be(i + 2) << 16 | be(i) }
    func signedBE(_ i: Int) -> Int { Int(Int16(truncatingIfNeeded: be(i))) }
    func signedLE(_ i: Int) -> Int { Int(Int16(truncatingIfNeeded: le(i))) }
    func signedBE32(_ i: Int) -> Int { Int(Int32(truncatingIfNeeded: be32(i))) }
    func signedLE32(_ i: Int) -> Int { Int(Int32(truncatingIfNeeded: le32(i))) }
    func slice(_ range: Range<Int>) -> BatteryBytes { BatteryBytes(Array(bytes[range])) }

    func cells(_ offset: Int, _ number: Int, little: Bool = false) -> [Double] {
        guard offset <= count else { return [] }
        return (0..<min(number, (count - offset) / 2, 64)).compactMap { index in
            let position = offset + index * 2
            let value = little ? le(position) : be(position)
            return (Double(value) / 1000).batteryRange(0.5...6)
        }
    }

    static func crc(_ bytes: some Sequence<UInt8>, polynomial: Int = 0xa001) -> Int {
        var accumulator = 0xffff
        for byte in bytes {
            accumulator ^= Int(byte)
            for _ in 0..<8 {
                accumulator = (accumulator >> 1) ^ (accumulator & 1 == 1 ? polynomial : 0)
            }
        }
        return accumulator
    }

    static func read(_ slave: UInt8, _ register: UInt16, _ quantity: UInt8, reverseCRC: Bool = false) -> [UInt8] {
        let request = [slave, 3, UInt8(register >> 8), UInt8(truncatingIfNeeded: register), 0, quantity]
        let checksum = crc(request)
        let low = UInt8(truncatingIfNeeded: checksum)
        let high = UInt8(checksum >> 8)
        return request + (reverseCRC ? [high, low] : [low, high])
    }

    static func additive(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [bytes.reduce(0, &+)]
    }

    static func framedAdditive(_ prefix: [UInt8]) -> [UInt8] {
        Array(prefix.dropLast()) + [prefix.dropLast().reduce(0, &+)]
    }
}

extension Double {
    func batteryRange(_ range: ClosedRange<Double>) -> Double? { range.contains(self) ? self : nil }
}

extension Reading {
    mutating func batterySwitches(charge: Bool? = nil, discharge: Bool? = nil, balance: Bool? = nil) {
        if let charge { values["chargeMosState"] = charge ? 1 : 0 }
        if let discharge { values["dischargeMosState"] = discharge ? 1 : 0 }
        if let balance { values["balanceState"] = balance ? 1 : 0 }
    }

    mutating func batteryCapacity(_ capacity: Double?, remaining: Double? = nil) {
        values["capacityAh"] = capacity
        if let remaining {
            values["remainingAh"] = remaining
        } else if let capacity, let soc = values["soc"] {
            values["remainingAh"] = capacity * soc / 100
        }
    }

    func completeBatteryReading() -> Reading? {
        var result = self
        if let current = values["currentA"], let voltage = values["voltageV"] {
            result.values["powerW"] = (voltage * current).rounded()
        }
        if let high = cells.max(), let low = cells.min() {
            result.values["highCellV"] = high
            result.values["lowCellV"] = low
            result.values["deltaV"] = high - low
            result.values["averageCellV"] = cells.reduce(0, +) / Double(cells.count)
            result.values["seriesCount"] = values["seriesCount"] ?? Double(cells.count)
        }
        result.values["temperatureC"] = values["temperatureC"] ?? temperatures.first ?? values["mosTemperatureC"]
        return result.values.isEmpty && result.text.isEmpty ? nil : result
    }
}
