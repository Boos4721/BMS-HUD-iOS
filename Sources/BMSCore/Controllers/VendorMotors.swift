import Foundation

final class MetisMotor: MotorWire {
    let interval = 1.0
    private let ids = [0x73,0x7d,0x7f,0x81,0x7e,0x79,0x80,0x7c,0x7a,0x6f,0x70,0x71,0x72,0x3d,0xaf]
    func request() -> [UInt8]? {
        var frame: [UInt8] = [0x3f,0x3f,1,0,0,UInt8(ids.count)] + ids.map(UInt8.init)
        frame += [UInt8((MotorFrame.crc(frame) >> 8) & 255), UInt8(MotorFrame.crc(frame) & 255),0x3e,0x3e]
        return frame
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h.count >= 2, h[0] == 0x3f, h[1] == 0x3f else { return 0 }
        guard h.count >= 6 else { return nil }
        return h.be(4) <= 502 ? h.be(4) + 10 : 0
    }
    func valid(_ b: MotorFrame) -> Bool {
        let end = b.count - 4
        return b.count >= 10 && b[2] == 0x81 && b[3] == 0 && b[ b.count - 2 ] == 0x3e && b[b.count - 1] == 0x3e && MotorFrame.crc(b.bytes.prefix(end)) == b.be(end)
    }
    func receive(_ b: MotorFrame) -> Reading? {
        var values = [Int: Int]()
        var i = 6, end = b.count - 4
        while i < end {
            guard i + 2 <= end, i + 2 + b[i + 1] <= end else { return nil }
            let length = b[i + 1]
            var value = 0
            for byte in b.bytes.dropFirst(i + 2).prefix(length) { value = value &* 256 &+ Int(byte) }
            values[b[i]] = value
            i += length + 2
        }
        guard ids.contains(where: { values[$0] != nil }) else { return nil }
        let v = values[0x81].map { Double($0) * 0.5 }
        let a = values[0x7e].map { Double($0) / 16 }
        var out = Reading(motorVoltage: v, current: a, rpm: values[0x7d].map(Double.init))
        out.values["phaseCurrentSingleA"] = values[0x80].map { Double($0) / 16 }
        out.values["controllerTemperatureC"] = values[0x7c].map { Double($0 - 50) }
        out.values["motorTemperatureC"] = values[0x7a].map { Double($0 - 50) }
        out.values["throttleVoltageV"] = values[0x79].map { Double($0) * 0.02 }
        if let gear = values[0x7f] { out.text["gearText"] = [0: "P", 10: "R", 9: "A", 8: "C", 7: "H", 6: "F"][gear] ?? String(gear) }
        if let status = values[0xaf] {
            out.values["braking"] = status & 8 != 0 ? 1 : 0
            out.values["tcsEnabled"] = status & (1 << 13) != 0 ? 1 : 0
        }
        let faultIDs = [0x73,0x6f,0x70,0x71,0x72]
        let faults = faultIDs.compactMap { id -> String? in guard let code = values[id], code != 0 else { return nil }; return String(format: "%02X:%X", id, code) }
        out.text["rawFaultCode"] = faults.joined(separator: " ")
        out.text["faultText"] = faults.isEmpty ? "" : "控制器故障"
        return out
    }
}

final class SuniuMotor: MotorWire {
    let interval = 0.05
    private var elapsed = 0
    private var function: [UInt8]?
    private var fault = 0
    private var faultText = ""
    func startup() -> [[UInt8]] { [frame(0xd0)] }
    func request() -> [UInt8]? {
        elapsed += 50
        if elapsed % 330 == 0 { return frame(0xd3, [0xf3]) }
        if elapsed % 1020 == 510 { return frame(0xd3, [0xf0]) }
        if elapsed % 1020 == 0 { return frame(0xd3, [0xf1]) }
        if elapsed % 3100 == 0 { return frame(0xd0) }
        return nil
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h[0] == 0x28 else { return 0 }
        guard h.count >= 2 else { return nil }
        return h[1] < 252 ? h[1] + 4 : 0
    }
    func valid(_ b: MotorFrame) -> Bool { b.count >= 5 && b[b.count - 1] == 0x29 && b.bytes.dropFirst().dropLast(2).reduce(0, ^) == b[b.count - 2] }
    func receive(_ b: MotorFrame) -> Reading? {
        guard b[2] == 0x93 else { return nil }
        let p = b.slice(3..<(b.count - 2))
        guard p.count > 0 else { return nil }
        switch p[0] {
        case 0xf0:
            if p.count >= 5 { fault = p.big32(1); faultText = MotorFrame.flagsPayload(p, FAULTS) }
            return nil
        case 0xf1:
            if p.count >= 5 { function = Array(p.bytes.dropFirst().prefix(4)) }
            return nil
        case 0xf3: guard p.count >= 15 else { return nil }
        default: return nil
        }
        let fn = function
        let rpm = p.signedBE(11), reverse = (fn.map { $0[1] & 0x10 != 0 } ?? false) || (fn.map { $0[2] & 0x80 != 0 } ?? false) || rpm < 0
        let v = p.signedBE(1) / 10, a = p.signedBE(3) / 10
        var out = Reading(motorVoltage: v, current: a, rpm: rpm, reverse: reverse)
        out.values["phaseCurrentSingleA"] = p.signedBE(5) / 10
        out.values["controllerTemperatureC"] = p.signedBE(7) / 10
        out.values["motorTemperatureC"] = p.signedBE(9) / 10
        out.values["throttlePercent"] = p.signedBE(13) / 10
        if let fn {
            let f0 = Int(fn[0]), f1 = Int(fn[1]), f2 = Int(fn[2])
            out.values["motorEnabled"] = f0 & 0x80 != 0 ? 1 : 0
            out.values["pGearProtectionActive"] = f0 & 1 != 0 ? 1 : 0
            out.values["sideStandActive"] = f0 & 2 != 0 ? 1 : 0
            out.values["chargeProtectionActive"] = f0 & 4 != 0 ? 1 : 0
            out.values["seatOccupied"] = f0 & 8 != 0 ? 1 : 0
            out.values["learningProtectionActive"] = f0 & 0x10 != 0 ? 1 : 0
            out.values["cruiseEnabled"] = f1 & 8 != 0 ? 1 : 0
            out.values["powerRecoveryActive"] = f1 & 0x80 != 0 ? 1 : 0
            out.values["braking"] = f2 & 4 != 0 ? 1 : 0
            out.values["tcsEnabled"] = f2 & 0x10 != 0 ? 1 : 0
            out.values["theftProtectionEnabled"] = f2 & 2 != 0 ? 1 : 0
            out.text["gearText"] = String(f1 & 7)
        }
        out.text["rawFaultCode"] = MotorFrame.code(fault, width: 8)
        out.text["faultText"] = faultText
        if out.values["braking"] == 1 { out.text["runtimeStateText"] = "制动" }
        return out
    }
    private func frame(_ cmd: Int, _ data: [UInt8] = []) -> [UInt8] {
        let body = [UInt8(0x28), UInt8(data.count + 1), UInt8(cmd)] + data
        return body + [body.dropFirst().dropLast().reduce(0, ^), 0x29]
    }
    private static let FAULTS = [["过流故障","位置传感器故障","零点故障","缺相故障"], ["电控故障","堵转故障","欠压故障","过压故障","超压故障","油门故障","刹车故障","超速故障"], ["电控温度传感器故障","电机温度传感器故障"], ["油门需要复位","刹车需要复位"]]
    private var FAULTS: [[String]] { Self.FAULTS }
}

private extension MotorFrame {
    static func flagsPayload(_ frame: MotorFrame, _ bytes: [[String]]) -> String {
        bytes.enumerated().flatMap { group, labels in labels.enumerated().compactMap { bit, name in frame[group + 1] & (1 << bit) != 0 ? name : nil } }.joined(separator: "、")
    }
}
