import Foundation

final class YuanquMotor: MotorWire {
    let interval = 0.8
    private var state = State()
    private var probe = 0
    private let addresses = [226,232,238,0,6,12,18,226,232,238,24,30,36,42,226,232,238,48,93,99,105,226,232,238,124,130,136,142,226,232,238,148,154,160,166,226,232,238,172,178,184,190,226,232,238,196,202,208,226,232,238,214,220,244,250]

    func startup() -> [[UInt8]] { [motorHex("AA46A0A00688A0D7")] }
    func request() -> [UInt8]? {
        if state.variant == .modern { return nil }
        if state.variant == .legacy { return motorHex("AA13EC075F5F6E91") }
        let probes = ["AA17E8F11351FE01", "AA13EC075F5F6E91", "AA13EC07096F28D7", "AA46A0A00688A0D7"]
        defer { probe = (probe + 1) % probes.count }
        return motorHex(probes[probe])
    }
    func length(_ h: MotorFrame) -> Int? { h[0] == 0xaa ? (h.count < 16 ? nil : 16) : 0 }
    func valid(_ b: MotorFrame) -> Bool {
        if b[1] & 0xc0 == 0x80 { return MotorFrame.crc(b.bytes.prefix(14), seed: 0x7f3c) == b.le(14) }
        return b.bytes.prefix(14).reduce(0) { ($0 + Int($1)) & 0xffff } == b.be(14)
    }
    func receive(_ b: MotorFrame) -> Reading? {
        if b[1] & 0xc0 == 0x80 {
            if state.variant != .modern { state = State(variant: .modern) }
            guard let address = addresses[safe: b[1] & 0x7f] else { return nil }
            switch address {
            case 130: state.throttle = Double(b.le(2)) / 100
            case 214:
                state.status1 = b.le(4); state.status2 = b.le(6); state.status3 = b.le(8)
                state.selfLearning = state.status1 & 0x20 != 0; state.fieldWeakening = state.status2 & 0x08 != 0
                state.motorEnabled = state.status1 & 0x2000 != 0; state.mosTemperature = b.signedLE(12)
            case 226:
                state.gearByte = b[2]; state.alarmLow = b[4]; state.alarmHigh = b[5] & 0x7f
                state.braking = b[5] & 0x80 != 0; state.rpm = b.signedLE(8)
            case 232: state.voltage = b.signedLE(2) / 10; state.current = b.signedLE(6) / 4
            case 238:
                state.phaseA = 1.953125 * sqrt(Double(b.u24be(6)))
                state.phaseC = 1.953125 * sqrt(Double(b.u24be(9)))
            case 244: state.motorTemperature = b.signedLE(2)
            case 250: state.brakeWord = b.le(6)
            default: break
            }
            return snapshot()
        }
        if state.variant != .legacy { state = State(variant: .legacy) }
        switch b[1] {
        case 0x00:
            state.gearByte = b[4]; state.alarmLow = b[8]; state.alarmHigh = b[9] & 0x7f
            state.braking = b[9] & 0x80 != 0; state.rpm = nil
        case 0x01:
            state.voltage = b.signedBE(2) / 10; state.current = b.signedBE(4) / 4
            state.fieldWeakening = b[7] & 1 != 0
        case 0x02:
            state.phaseA = 1.953125 * sqrt(Double(b.u24be(2)))
            state.phaseC = 1.953125 * sqrt(Double(b.u24be(9)))
        case 0x04: state.mosTemperature = Double(b[4])
        case 0x0d:
            let raw = b[2]
            state.motorTemperature = Double(raw > 200 ? raw - 256 : raw)
            state.throttle = 3.3 * Double(b.be(4)) * 1.5 / 4096
        case 0x0f:
            state.brakeWord = b.be(4); state.status1 = b.be(6); state.status2 = b.be(8); state.status3 = b.be(10)
            state.selfLearning = state.status1 & 0x20 != 0; state.motorEnabled = state.status1 & 0x2000 != 0
        default: return nil
        }
        return snapshot()
    }

    private func snapshot() -> Reading {
        let rawGear = state.gearByte.map { $0 & 0x0f }
        let base = rawGear.map { $0 & 3 }
        let control = rawGear.map { state.variant == .legacy ? (($0 >> 2) ^ 2) & 3 : ($0 >> 2) & 3 }
        let gearText: String = {
            if state.brakeWord & 0x0800 != 0 { return "H" }
            if state.brakeWord & 0x0002 != 0 { return "XH" }
            if state.status2 & 0x0200 != 0 { return "A" }
            if base == 1 { return state.status3 & 4 != 0 ? "BST" : ([0: "1", 1: "2"][control ?? -1] ?? "3") }
            if base == 2 { return "R" }
            if base == 0 { return "P" }
            return base == nil ? "" : "?"
        }()
        let direction: Int
        if let gearByte = state.gearByte, gearByte & 0x20 != 0, let base {
            let forward = gearByte & 0x10 == 0 ? (base < 2 || base == 3) : (base >= 2 || base == 3)
            direction = forward ? 1 : -1
        } else { direction = 0 }
        var out = Reading(motorVoltage: state.voltage, current: state.current, rpm: state.rpm, reverse: direction < 0)
        out.text["gearText"] = gearText
        out.text["directionText"] = direction > 0 ? "前进" : direction < 0 ? "倒车" : "停止"
        out.values["phaseCurrentA"] = state.phaseA; out.values["phaseCurrentC"] = state.phaseC
        let phases = [state.phaseA, state.phaseC].compactMap { $0 }.map(abs)
        if !phases.isEmpty {
            out.values["phaseCurrentPeakA"] = phases.max()
            out.values["phaseCurrentRmsA"] = sqrt(phases.reduce(0) { $0 + $1 * $1 } / Double(phases.count))
        }
        out.values["motorTemperatureC"] = state.motorTemperature; out.values["mosTemperatureC"] = state.mosTemperature
        out.values["throttleVoltageV"] = state.throttle
        out.values["selfLearning"] = state.selfLearning.map { $0 ? 1 : 0 }
        out.values["fieldWeakening"] = state.fieldWeakening.map { $0 ? 1 : 0 }
        out.values["motorEnabled"] = state.motorEnabled.map { $0 ? 1 : 0 }
        out.values["braking"] = state.braking.map { $0 ? 1 : 0 }
        if state.status3 != 0 { out.text["runtimeStateText"] = String(format: "状态 0x%04X", state.status3) }
        var faults = [String]()
        if state.alarmLow & 1 != 0 { faults.append("电机霍尔故障") }
        if state.alarmLow & 2 != 0 { faults.append("油门踏板故障") }
        if state.alarmLow & 4 != 0 { faults.append("电流保护重启") }
        if state.alarmLow & 8 != 0 { faults.append("相电流突变") }
        if state.alarmLow & 0x10 != 0 { faults.append(state.status2 & 0x8000 != 0 ? "过压故障" : "欠压故障") }
        if state.alarmLow & 0x20 != 0 { faults.append("防盗/报警") }
        if state.alarmLow & 0x40 != 0 { faults.append("电机过温") }
        if state.alarmLow & 0x80 != 0 { faults.append("控制器过温") }
        if state.alarmHigh & 1 != 0 { faults.append("相电流溢出") }
        if state.alarmHigh & 2 != 0 { faults.append("相线零点故障") }
        if state.alarmHigh & 4 != 0 { faults.append(state.status1 & 0x0800 != 0 ? "缺相故障" : "相线短路") }
        if state.alarmHigh & 8 != 0 { faults.append("线电流零点故障") }
        if state.alarmHigh & 0x10 != 0 { faults.append("MOSFET 上桥故障") }
        if state.alarmHigh & 0x20 != 0 { faults.append("MOSFET 下桥故障") }
        if state.alarmHigh & 0x40 != 0 { faults.append("MOS 电流保护") }
        if state.brakeWord & 0x8000 != 0 { faults.append("刹车故障") }
        let alarmCode = (state.alarmHigh & 0x7f) << 8 | state.alarmLow
        out.text["rawFaultCode"] = alarmCode == 0 ? "" : String(format: "0x%04X", alarmCode)
        out.text["faultText"] = faults.joined(separator: "、")
        return out
    }

    private struct State {
        var variant = Variant.unknown
        var voltage: Double?, current: Double?, phaseA: Double?, phaseC: Double?, rpm: Double?
        var motorTemperature: Double?, mosTemperature: Double?, throttle: Double?
        var gearByte: Int?, selfLearning: Bool?, fieldWeakening: Bool?, motorEnabled: Bool?, braking: Bool?
        var status1 = 0, status2 = 0, status3 = 0, brakeWord = 0, alarmLow = 0, alarmHigh = 0
        init(variant: Variant = .unknown) { self.variant = variant }
    }
    private enum Variant { case unknown, modern, legacy }
}

private extension Collection {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}
