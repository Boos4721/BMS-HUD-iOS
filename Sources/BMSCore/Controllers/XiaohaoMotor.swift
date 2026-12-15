import Foundation

/// Follows the standard Xiaohao handshake and monitor path. It deliberately omits
/// guessed passwords and alternate verification schemes.
final class XiaohaoMotor: MotorWire {
    let interval = 0.2
    private let password: String
    private var sessionKey = 0x66
    private var stage = Stage.handshake
    private var ticks = 0
    private var queue = [[UInt8]]()
    private(set) var notice: String?
    init(password: String) { self.password = String(password.filter(\.isNumber).prefix(6)) }
    func startup() -> [[UInt8]] { [build(0x20, [])] }
    func request() -> [UInt8]? {
        if !queue.isEmpty { return queue.removeFirst() }
        ticks += 1
        switch stage {
        case .handshake: return ticks % 5 == 0 ? build(0x20, []) : nil
        case .verify: return nil
        case .parameters: return ticks % 10 == 0 ? build(0x28, []) : nil
        case .pdu: if ticks >= 8 { stage = .monitor; ticks = 0; return build(0x27, []) }; return nil
        case .monitor: return build(0x27, [])
        }
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h[0] == 0x68 else { return 0 }
        guard h.count >= 5 else { return nil }
        return h[4] <= 200 ? h[4] + 7 : 0
    }
    func valid(_ b: MotorFrame) -> Bool { decode(b) != nil }
    func receive(_ b: MotorFrame) -> Reading? {
        guard let decoded = decode(b) else { return nil }
        switch decoded.command {
        case 0xa0:
            guard (1...2).contains(decoded.payload.count) else { stage = .handshake; return nil }
            sessionKey = Int(decoded.payload[0])
            stage = .verify; ticks = 0
            if decoded.payload.count == 2 {
                guard password.count == 6 else { notice = "小号控制器需要6位用户密码，请在设置中填写"; return nil }
                notice = "正在验证用户提供的小号控制器密码"
                queue.append(buildVerify(password: Array(password.utf8)))
            } else {
                queue.append(buildVerify(password: []))
            }
        case 0xa1:
            guard decoded.payload.count == 1, [0, 1].contains(Int(decoded.payload[0])) else {
                if !password.isEmpty { notice = "小号控制器密码验证失败，请检查密码" }
                return nil
            }
            stage = .parameters; ticks = 0; queue.append(build(0x28, [])); notice = nil
        case 0xa8:
            guard decoded.payload.count == 128 else { return nil }
            stage = .pdu; ticks = 0; queue.append(build(0x25, []))
        case 0xa5:
            stage = .monitor; ticks = 0; queue.append(build(0x27, []))
        case 0xa7:
            stage = .monitor
            return parseMonitor(decoded.payload)
        default: break
        }
        return nil
    }
    private func build(_ command: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let header: [UInt8] = [0x68,0x02,0x10,command,UInt8(payload.count)]
        let crc = MotorFrame.crc(header + payload)
        return header + payload.map { UInt8((Int($0) + sessionKey) & 255) } + [UInt8(crc >> 8),UInt8(crc & 255)]
    }
    private func buildVerify(password: [UInt8]) -> [UInt8] {
        var rng = SystemRandomNumberGenerator()
        let low = Int.random(in: 0..<256, using: &rng), high = Int.random(in: 0..<256, using: &rng)
        let plain = [UInt8(low), UInt8((0x02-low)&255), UInt8(high), UInt8(((sessionKey ^ 2)-high)&255)] + password
        return build(0x21, plain)
    }
    private func decode(_ b: MotorFrame) -> (command: Int, payload: [UInt8])? {
        guard b.count >= 7, b[0] == 0x68, b[1] == 0x10, b[2] == 2, b.count == b[4]+7 else { return nil }
        let wire = Array(b.bytes.dropFirst(5).dropLast(2)), actualBE = b.be(b.count-2), actualLE = b.le(b.count-2)
        for key in Set([sessionKey,0x66,0]) {
            let plain = wire.map { UInt8((Int($0) - key) & 255) }
            guard MotorFrame.crc(Array(b.bytes.prefix(5)) + plain) == actualBE || MotorFrame.crc(Array(b.bytes.prefix(5)) + plain) == actualLE else { continue }
            return (b[3],plain)
        }
        return nil
    }
    private func parseMonitor(_ p: [UInt8]) -> Reading? {
        guard p.count == 12 || p.count == 14 else { return nil }
        let v = Double(le(p,0))/10, a = Double(sle(p,2))/10, rpm = Double(sle(p,4))
        let high = Int(p[8]), low = Int(p[9]), fault = Int(p[10]) | Int(p[11]) << 8
        var out = Reading(motorVoltage:v,current:a,rpm:rpm,reverse:low&0x80 != 0)
        out.values["controllerTemperatureC"] = Double(p[6])-25
        out.values["motorTemperatureC"] = Double(p[7])-25
        out.text["gearText"] = high&1 != 0 ? "P 档" : low&3 == 1 ? "1 档" : low&3 == 2 ? "2 档" : low&3 == 3 ? "1/2 档" : ""
        out.values["parked"] = high&1 != 0 ? 1:0
        out.values["braking"] = low&8 != 0 ? 1:0
        out.values["tcsEnabled"] = high&8 != 0 ? 1:0
        out.values["sideStandActive"] = high&4 != 0 ? 1:0
        out.values["chargeProtectionActive"] = high&2 != 0 ? 1:0
        out.values["hdcEnabled"] = high&16 != 0 ? 1:0
        out.values["arbEnabled"] = high&32 != 0 ? 1:0
        out.values["theftProtectionEnabled"] = low&16 != 0 ? 1:0
        out.values["speedLimited"] = low&32 != 0 ? 1:0
        out.values["cruiseEnabled"] = low&64 != 0 ? 1:0
        let labels = ["电机过温","堵转","转把故障","","","","","","MOS 自检故障","过流","过低压","过高压","过温","欠压","缺相","HALL 故障"]
        out.text["rawFaultCode"] = MotorFrame.code(fault)
        out.text["faultText"] = MotorFrame.flags(fault, labels)
        if fault != 0 { out.text["runtimeStateText"] = "故障" }
        return out
    }
    private enum Stage { case handshake, verify, parameters, pdu, monitor }
}
