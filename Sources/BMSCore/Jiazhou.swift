import Foundation

/// Read-only DS/E bridge. A response advances only the command currently in flight.
public final class Jiazhou: ControllerProtocol {
    public enum Step: UInt8, Sendable { case discovery = 0xa2, identity = 0xa0, descriptor = 0xa3, sample = 0xa4 }
    public private(set) var step = Step.discovery
    public private(set) var model: String?
    public let pollInterval = 0.5
    private var pending = [UInt8]()
    private var node: UInt16 = 0
    private static let fields: [(UInt16, String, ClosedRange<Int64>)] = [
        (0x448, "busVoltageV", 10...150), (0x450, "busCurrentA", -800...800),
        (0x452, "motorRpm", -30000...30000), (0x456, "motorTemperatureC", -50...250),
        (0x458, "phaseCurrentSingleA", -2000...2000), (0x462, "mosTemperatureC", -50...200),
        (0x465, "rawFaultCode", 0...0xffffffff), (0x463, "gearText", 0...255)
    ]

    public init() {}
    public var notice: String? {
        switch step {
        case .discovery: "正在寻找甲胄节点"
        case .identity: "正在读取设备信息"
        case .descriptor: "正在读取参数描述"
        case .sample: "甲胄数值未标定，仅供对照原始读数。"
        }
    }
    public func reset() {
        step = .discovery
        model = nil
        pending.removeAll()
        node = 0
    }
    public func poll() -> [[UInt8]] {
        let body: [UInt8]
        switch step {
        case .discovery: body = [1, 244]
        case .identity: body = [UInt8(node >> 8), UInt8(truncatingIfNeeded: node)]
        case .descriptor: body = [1, UInt8(truncatingIfNeeded: node)]
        case .sample:
            body = Self.fields.flatMap { [UInt8($0.0 >> 8), UInt8(truncatingIfNeeded: $0.0), 0, 0] }
        }
        return [[0x60, step.rawValue, 0, UInt8(body.count)] + body]
    }

    public func ingest(_ bytes: [UInt8]) -> [Reading] {
        pending.append(contentsOf: bytes.suffix(65539))
        var output = [Reading]()
        var i = 0
        while pending.count - i >= 4 {
            guard pending[i] == 0x60, pending[i+1] == step.rawValue else { i += 1; continue }
            let length = Int(pending[i+2]) * 256 + Int(pending[i+3])
            if step != .descriptor && length > 4096 { i += 1; continue }
            let end = i + 4 + length
            guard end <= pending.count else { break }
            let payload = pending[(i+4)..<end]
            switch step {
            case .discovery:
                if let fields = try? PackedFields.unpack(payload),
                   let number = fields.compactMap(\.integer).first, let id = UInt16(exactly: number) {
                    node = id
                    model = fields.compactMap(\.string).first
                    step = .identity
                }
            case .identity: step = .descriptor
            case .descriptor: step = .sample
            case .sample:
                if let fields = try? PackedFields.unpack(payload), let sample = reading(fields) {
                    output.append(sample)
                }
            }
            i = end
        }
        pending.removeFirst(i)
        return output
    }

    private func reading(_ fields: [PackedFields.Item]) -> Reading? {
        guard fields.count == Self.fields.count else { return nil }
        var sample = Reading(uncalibrated: true)
        sample.text["model"] = model
        for ((_, name, bounds), item) in zip(Self.fields, fields) {
            guard let n = item.integer, n != 0xffffff else { continue }
            sample.raw[name] = n
            guard bounds.contains(n) else { continue }
            switch name {
            case "rawFaultCode": sample.text[name] = "0x" + String(n, radix: 16, uppercase: true)
            case "gearText": sample.text[name] = String(n)
            default: sample.values[name] = Double(n)
            }
        }
        return ["busVoltageV", "busCurrentA", "motorRpm"].contains { sample.raw[$0] != nil } ? sample : nil
    }
}

/// The bridge sends a flat MessagePack array. Do not coerce unknown objects into numbers.
private struct PackedFields {
    enum Item {
        case int(Int64), text(String), absent
        var integer: Int64? { if case let .int(value) = self { value } else { nil } }
        var string: String? { if case let .text(value) = self { value } else { nil } }
    }
    enum Invalid: Error { case payload }
    private var data: ArraySlice<UInt8>
    static func unpack(_ data: ArraySlice<UInt8>) throws -> [Item] {
        var stream = Self(data: data)
        let count: Int
        switch try stream.byte() {
        case let b where b >> 4 == 9: count = Int(b & 15)
        case 0xdc: count = Int(try stream.number(2))
        case 0xdd: count = Int(try stream.number(4))
        default: throw Invalid.payload
        }
        guard count <= 64 else { throw Invalid.payload }
        let items = try (0..<count).map { _ in try stream.item() }
        guard stream.data.isEmpty else { throw Invalid.payload }
        return items
    }
    mutating func byte() throws -> UInt8 {
        guard let b = data.popFirst() else { throw Invalid.payload }
        return b
    }
    mutating func number(_ size: Int) throws -> UInt64 {
        var result: UInt64 = 0
        for _ in 0..<size { result = (result << 8) | UInt64(try byte()) }
        return result
    }
    mutating func item() throws -> Item {
        let tag = try byte()
        switch tag {
        case 0...127: return .int(Int64(tag))
        case 224...255: return .int(Int64(Int8(bitPattern: tag)))
        case 0xc0, 0xc2, 0xc3: return .absent
        case 0xcc...0xcf:
            guard let n = Int64(exactly: try number(1 << (tag - 0xcc))) else { throw Invalid.payload }
            return .int(n)
        case 0xd0...0xd3:
            let size = 1 << (tag - 0xd0)
            let shift = (8 - size) * 8
            return .int(Int64(bitPattern: try number(size) << shift) >> shift)
        case 0xa0...0xbf, 0xd9...0xdb:
            let length = tag < 0xc0 ? Int(tag & 31) : Int(try number(1 << (tag - 0xd9)))
            guard length <= data.count, let text = String(bytes: data.prefix(length), encoding: .utf8) else { throw Invalid.payload }
            data = data.dropFirst(length)
            return .text(text)
        default: throw Invalid.payload
        }
    }
}
