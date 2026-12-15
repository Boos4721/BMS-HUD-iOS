import Foundation

protocol BatteryWire: AnyObject {
    var setup: [[UInt8]] { get }
    var requests: [[UInt8]] { get }
    var notice: String? { get }
    func decode(_ frame: BatteryBytes) -> Reading?
}

extension BatteryWire {
    var setup: [[UInt8]] { [] }
    var notice: String? { nil }
}

/// A single peripheral owns its decoder, including partial frames and negotiated variants.
public final class BatteryDecoder: BMSProtocol {
    private let profile: String
    private let create: () -> any BatteryWire
    private var wire: any BatteryWire
    private var pending: [UInt8] = []
    private var sequence = 0
    private var gatt: (service: String, notify: [String], write: String)?

    public init(profile: String, matchCode: String = "", channel: String = "default", deviceName: String = "") {
        self.profile = profile
        create = {
            switch profile {
            case "ant": return AntBattery(v2Only: !["default", "ffe1", ""].contains(channel.lowercased()))
            case "jk": return JKBattery()
            case "jbd": return JBDBattery()
            case "daly": return DalyBattery()
            case "yybms": return YYBattery()
            case "mtxny": return MingTangBattery()
            case "baolian": return BaolianBattery()
            case "huajiyuan": return HuajiyuanBattery(name: deviceName)
            case "tianneng": return TiannengBattery()
            case "lanbao": return LanbaoMeter(code: matchCode)
            case "fengrui": return FengruiMeter()
            case "luxing": return LuxingMeter()
            default: return UnknownBattery()
            }
        }
        wire = create()
    }

    public var pollInterval: TimeInterval {
        switch profile {
        case "jk": 5
        case "yybms": 0.7
        case "fengrui": 1.2
        case "jbd", "daly", "mtxny": 1
        default: 0.5
        }
    }

    public var notice: String? { wire.notice }

    public func configureGatt(service: String, notify: [String], write: String) {
        gatt = (service, notify, write)
        (wire as? HuajiyuanBattery)?.configure(service: service, notify: notify, write: write)
    }

    public func reset() {
        pending.removeAll()
        sequence = 0
        wire = create()
        if let gatt { configureGatt(service: gatt.service, notify: gatt.notify, write: gatt.write) }
    }

    public func initialCommands() -> [[UInt8]] { wire.setup }

    public func poll() -> [[UInt8]] {
        let choices = wire.requests
        guard !choices.isEmpty else { return [] }
        defer { sequence = (sequence + 1) % choices.count }
        return [choices[sequence % choices.count]]
    }

    public func ingest(_ bytes: [UInt8]) -> [Reading] {
        guard !bytes.isEmpty else { return [] }
        if let mingTang = wire as? MingTangBattery { return mingTang.ingest(bytes) }
        pending += bytes
        if pending.count > 8192 { pending = Array(pending.suffix(8192)) }
        var readings: [Reading] = []
        var cursor = 0
        var partial: Int?
        // A corrupt length must not block a later complete, checksummed frame.
        while cursor < pending.count {
            let remaining = pending.count - cursor
            if remaining < 3 { partial = partial ?? cursor; break }
            let size = frameSize(at: cursor, available: remaining)
            if size > remaining { partial = partial ?? cursor }
            if size > 0 && size <= remaining {
                let frame = BatteryBytes(Array(pending[cursor..<(cursor + size)]))
                if valid(frame) {
                    if let reading = wire.decode(frame)?.completeBatteryReading() { readings.append(reading) }
                    cursor += size
                    partial = nil
                    continue
                }
            }
            cursor += 1
        }
        pending.removeFirst(partial ?? cursor)
        return readings
    }

    /// Returns zero for junk, or the required header/frame length.
    private func frameSize(at index: Int, available: Int) -> Int {
        func byte(_ i: Int) -> Int { Int(pending[index + i]) }
        let first = byte(0), second = byte(1), third = byte(2)
        switch profile {
        case "ant":
            if first == 0xaa && second == 0x55 { return 140 }
            guard first == 0x7e, [0xa1, 0xc1].contains(second), third == 0x11 else { return 0 }
            return available < 6 ? 6 : byte(5) + 10
        case "jk":
            guard first == 0x55, second == 0xaa, third == 0xeb else { return 0 }
            guard available >= 5 else { return 5 }
            return byte(3) == 0x90 && [1, 2, 3, 5, 6].contains(byte(4)) ? 300 : 0
        case "jbd":
            guard first == 0xdd, [3, 4].contains(second), [0, 0x80].contains(third) else { return 0 }
            return available < 4 ? 4 : byte(3) + 7
        case "daly":
            if first == 0xa5 && (0x90...0x96).contains(third) { return 13 }
            return [0x81, 0x51, 0xd2].contains(first) && second == 3 && [124, 128, 160, 162].contains(third) ? third + 5 : 0
        case "yybms":
            return second == 3 && [2, 8, 44, 84, 94, 158, 160].contains(third) ? third + 5 : 0
        case "tianneng":
            guard [1, 0xfe].contains(first), second == 3 else { return 0 }
            return available < 11 ? 11 : byte(10) + 13
        case "fengrui": return first == 0x55 && second == 3 && third == 74 ? 79 : 0
        case "luxing": return first == 1 && second == 3 && [96, 108].contains(third) ? third + 5 : 0
        case "lanbao":
            guard first == 0xfa, second == 0x50 else { return 0 }
            guard available >= 7 else { return 7 }
            let size = byte(5) * 256 + byte(6) + 10
            return byte(4) == 0x15 && (17...600).contains(size) ? size : 0
        case "huajiyuan", "baolian":
            if profile == "huajiyuan" {
                if first == 0x7b && (1...3).contains(second) { return third + 4 }
                if first == 0x7d || first == 0x7e {
                    let size = second * 256 + third + 4
                    return (9...512).contains(size) ? size : 0
                }
            }
            guard [0x3a, 0x3b].contains(first), second == 0x7e, third == 1 else { return 0 }
            return available < 6 ? 6 : byte(5) + 7
        default: return 0
        }
    }

    private func valid(_ frame: BatteryBytes) -> Bool {
        let f = frame.bytes, n = f.count
        switch profile {
        case "ant":
            if f[0] == 0xaa { return frame.be(n - 2) == f[4..<(n - 2)].reduce(0) { $0 + Int($1) } }
            return f.suffix(2) == [0xaa, 0x55] && BatteryBytes.crc(f[1..<(n - 4)]) == frame.le(n - 4)
        case "jk":
            // JK status replies are fixed-size binary records without a wire checksum.
            return true
        case "jbd":
            let sum = f[2..<(n - 3)].reduce(0) { $0 + Int($1) }
            return f.last == 0x77 && frame.be(n - 3) == (-sum & 0xffff)
        case "daly":
            if f[0] == 0xa5 { return f[3] == 8 && f.dropLast().reduce(0, &+) == f[n - 1] }
            return BatteryBytes.crc(f.dropLast(2)) == frame.be(n - 2)
        case "lanbao":
            return f.last == 0xe5 && BatteryBytes.crc(f.dropLast(3), polynomial: 0xc328) == frame.be(n - 3)
        case "baolian", "huajiyuan":
            if f[0] == 0x7b { return f.last == 0x7d && n == f[2] + 4 }
            if f[0] == 0x7d || f[0] == 0x7e {
                return f.last == 0x0d && BatteryBytes.crc(f[3..<(n - 3)]) == frame.le(n - 3)
            }
            return f.dropLast().reduce(0, &+) == f[n - 1]
        default: return BatteryBytes.crc(f.dropLast(2)) == frame.le(n - 2)
        }
    }
}

private final class UnknownBattery: BatteryWire {
    let requests: [[UInt8]] = []
    let notice: String? = "不支持的电池协议，请重新选择设备类型"
    func decode(_ frame: BatteryBytes) -> Reading? { nil }
}
