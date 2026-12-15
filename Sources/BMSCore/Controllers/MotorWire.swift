import Foundation

// The transport can split a notification at any byte, including in the header.
// A profile never sees a frame until it has passed the wire checksum.
protocol MotorWire: AnyObject {
    var interval: TimeInterval { get }
    var notice: String? { get }
    func startup() -> [[UInt8]]
    func request() -> [UInt8]?
    func length(_ header: MotorFrame) -> Int?
    func valid(_ frame: MotorFrame) -> Bool
    func receive(_ frame: MotorFrame) -> Reading?
}

extension MotorWire {
    var notice: String? { nil }
    func startup() -> [[UInt8]] { [] }
}

struct MotorFrame {
    let bytes: ArraySlice<UInt8>
    var count: Int { bytes.count }
    init(_ bytes: [UInt8]) { self.bytes = bytes[...] }
    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes }
    subscript(_ i: Int) -> Int { Int(bytes[bytes.startIndex + i]) }
    func slice(_ range: Range<Int>) -> MotorFrame {
        MotorFrame(bytes[(bytes.startIndex + range.lowerBound)..<(bytes.startIndex + range.upperBound)])
    }
    func be(_ i: Int) -> Int { self[i] << 8 | self[i + 1] }
    func u24be(_ i: Int) -> Int { self[i] << 16 | self[i + 1] << 8 | self[i + 2] }
    func le(_ i: Int) -> Int { self[i + 1] << 8 | self[i] }
    func signedBE(_ i: Int) -> Double { Double(Int16(truncatingIfNeeded: be(i))) }
    func signedLE(_ i: Int) -> Double { Double(Int16(truncatingIfNeeded: le(i))) }
    func little32(_ i: Int) -> Int { le(i) | le(i + 2) << 16 }
    func big32(_ i: Int) -> Int { be(i) << 16 | be(i + 2) }
    func float(_ i: Int) -> Double? {
        let result = Float(bitPattern: UInt32(little32(i)))
        return result.isFinite ? Double(result) : nil
    }
    var sumValid: Bool { bytes.dropLast().reduce(0, &+) == bytes.last }
    var aa55Length: Int? {
        guard self[0] == 0xaa else { return 0 }
        guard count >= 3 else { return nil }
        return self[1] == 0x55 && (2...125).contains(self[2]) ? self[2] + 3 : 0
    }

    static func crc(_ bytes: some Sequence<UInt8>, seed: Int = 0xffff) -> Int {
        var crc = seed
        for byte in bytes {
            crc ^= Int(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xa001 : 0) }
        }
        return crc
    }
    static func modbus(_ bytes: [UInt8]) -> [UInt8] {
        let sum = crc(bytes)
        return bytes + [UInt8(sum & 255), UInt8(sum >> 8)]
    }
    static func addingSum(_ bytes: [UInt8]) -> [UInt8] { bytes + [bytes.reduce(0, &+)] }
    static func crc32(_ bytes: some Sequence<UInt8>) -> Int {
        var crc = 0xffffffff
        for byte in bytes {
            crc ^= Int(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
        }
        return crc ^ 0xffffffff
    }
    static func flags(_ bits: Int, _ labels: [String]) -> String {
        labels.enumerated().compactMap { i, label in
            !label.isEmpty && bits & (1 << i) != 0 ? label : nil
        }.joined(separator: "、")
    }
    static func code(_ raw: Int, width: Int = 4) -> String {
        raw == 0 ? "" : String(format: "0x%0*X", Int32(width), UInt32(truncatingIfNeeded: raw))
    }
}

extension Array where Element == UInt8 {
    func chunked(into size: Int) -> [[UInt8]] {
        guard size > 0 else { return [] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

func le(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i+1]) << 8 }
func sle(_ b: [UInt8], _ i: Int) -> Int { Int(Int16(truncatingIfNeeded: le(b,i))) }
func u32(_ b: [UInt8], _ i: Int) -> Int { le(b,i) | le(b,i+2) << 16 }

func motorHex(_ value: String) -> [UInt8] {
    let bytes = Array(value.filter { $0.isHexDigit })
    return stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).compactMap { i in
        UInt8(String(bytes[i...i+1]), radix: 16)
    }
}

extension Reading {
    init(motorVoltage voltage: Double?, current: Double?, rpm: Double?, reverse: Bool? = nil) {
        self.init()
        values["busVoltageV"] = voltage
        values["busCurrentA"] = current
        if let voltage, let current { values["powerW"] = voltage * current }
        values["motorRpm"] = rpm
        if let rpm {
            text["directionText"] = (reverse ?? (rpm < 0)) ? "倒车" : rpm == 0 ? "停止" : "前进"
            text["runtimeStateText"] = rpm == 0 ? "待机" : "运行"
        }
    }
    mutating func indicators(_ bits: Int, _ names: [Int: String]) {
        for (bit, key) in names { values[key] = bits & (1 << bit) == 0 ? 0 : 1 }
    }
    mutating func faults(_ word: Int, _ labels: [String], width: Int = 4) {
        text["rawFaultCode"] = MotorFrame.code(word, width: width)
        text["faultText"] = MotorFrame.flags(word, labels)
    }
}

struct MotorStream {
    private var pending = [UInt8]()

    mutating func feed(_ bytes: [UInt8], codec: any MotorWire) -> [Reading] {
        pending.append(contentsOf: bytes)
        var results = [Reading]()
        var offset = 0
        var partial: Int?
        while offset < pending.count {
            let remaining = MotorFrame(pending[offset...])
            // nil needs more bytes, zero is noise. Remember a partial header but keep
            // searching for a complete frame behind a corrupted length field.
            guard let length = codec.length(remaining), length <= remaining.count else {
                if partial == nil { partial = offset }
                offset += 1
                continue
            }
            guard length > 0 else { offset += 1; continue }
            let frame = remaining.slice(0..<length)
            guard codec.valid(frame) else { offset += 1; continue }
            if let reading = codec.receive(frame) { results.append(reading) }
            offset += length
            partial = nil
        }
        pending.removeFirst(partial ?? offset)
        return results
    }
}
