import Foundation

final class LanshiMotor: MotorWire {
    let interval = 0.2
    private var polls = 0
    private var realtime = false
    private var fallback = false
    func reset() { polls = 0; realtime = false; fallback = false }
    func startup() -> [[UInt8]] { [classic(0x42, [0,0])] }
    func request() -> [UInt8]? {
        polls += 1
        if !fallback && !realtime && polls >= 8 { fallback = true; return classic(0x15, [0x19,0]) }
        return classic(0x40, [1,0])
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h.count >= 1, h[0] == 0x55 else { return 0 }
        guard h.count >= 7 else { return nil }
        let id = h.little32(1)
        return id != 0x02e0 ? 16 : h[6] == 68 ? 80 : 56
    }
    func valid(_ b: MotorFrame) -> Bool {
        if b.count == 16 { return b.bytes.dropLast().reduce(0, &+) == b[15] }
        if b.count == 56 { return b[1] == 0xe0 && b[2] == 2 && b.bytes.dropLast().reduce(0, &+) == b[55] }
        if b.count == 80 { return b.little32(1) == 0x02e0 && b[6] == 68 && MotorFrame.crc32(b.bytes[11..<75]) & 0xffff == b.le(7) }
        return false
    }
    func receive(_ b: MotorFrame) -> Reading? {
        guard b.count == 56 || b.count == 80 else { return nil }
        realtime = true
        let p = b.count == 80 ? b.slice(11..<75) : b
        let start = b.count == 80 ? 0 : 11
        let rpm = p.float(start), v = p.float(start + 4), a = p.float(start + 8)
        var out = Reading(motorVoltage: v, current: a, rpm: rpm)
        out.values["phaseCurrentSingleA"] = p.float(start + 12)
        out.values["mosTemperatureC"] = p.float(start + 20)
        out.values["throttleVoltageV"] = p.float(start + 28)
        if b.count == 80 {
            let fault = p.little32(24)
            out.values["motorTemperatureC"] = p.float(16)
            out.values["braking"] = p.le(32) == 0 ? 0 : 1
            out.values["theftProtectionEnabled"] = p.le(34) == 0 ? 0 : 1
            out.values["sideStandActive"] = p.le(36) == 0 ? 0 : 1
            out.values["seatOccupied"] = p.le(38) == 0 ? 0 : 1
            out.values["controllerSpeedKmh"] = p.float(40)
            out.faults(fault, ["过流", "过压", "母线电压低", "母线欠压", "掉高压", "逻辑电异常", "启动锁止", "转把故障", "内部故障", "通讯丢失", "电机位置传感器故障", "相线故障", "电机过温警告", "电机过温故障", "功率板过温警告", "功率板过温故障", "逻辑板过温警告", "逻辑板过温故障", "电机堵转", "预充故障", "转把警告", "工厂参数", "电机传感器故障", "电机温度跳变", "相线温度传感器故障", "相线温度传感器警告", "内部故障警告", "水温传感器故障", "热管理系统故障", "电机位置传感器警告"], width: 8)
        }
        return out
    }
    private func classic(_ cmd: UInt8, _ payload: [UInt8]) -> [UInt8] {
        var frame: [UInt8] = [0x55,0x70,0x06,0,0,0,0x08,cmd] + payload
        frame += [UInt8](repeating: 0, count: 15 - frame.count)
        frame.append(frame.reduce(0, &+))
        return frame
    }
}

final class GeruiteMotor: MotorWire {
    let interval = 0.25
    private let password: String
    private var queue = [[UInt8]]()
    private var ticks = 0
    private(set) var notice: String?
    init(password: String) { self.password = String(password.filter(\.isNumber).prefix(6)) }
    func startup() -> [[UInt8]] { [[0x95]] }
    func request() -> [UInt8]? {
        if !queue.isEmpty { return queue.removeFirst() }
        ticks += 1
        if ticks >= 6 { ticks = 0; return [0x95] }
        return nil
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h.count >= 2 else { return nil }
        if h[0] == 0xf5 && h[1] == 4 { return 3 }
        if h[0] == 0xec && h[1] == 0x9f { return 25 }
        return 0
    }
    func valid(_ b: MotorFrame) -> Bool { true }
    func receive(_ b: MotorFrame) -> Reading? {
        if b[0] == 0xf5 {
            switch b[2] {
            case 0xff: queue.append([0x96]); notice = "格锐特调无需连接密码"
            case 0x80:
                guard password.count == 6 else { notice = "需要6位连接密码，请在设置中填写"; return nil }
                let bytes = [UInt8(0x95),6] + password.compactMap(\.wholeNumberValue).map(UInt8.init)
                queue.append(bytes + [bytes.reduce(0, ^)])
                notice = "正在验证用户提供的格锐特调密码"
            case 0x88: queue.append([0x96]); notice = "密码验证成功"
            case 0xee: notice = "密码验证失败，请检查连接密码"
            default: break
            }
            return nil
        }
        let fault = b[2], modes = b[12], ext = b[13], pairs = max(1,b[14])
        let braking = fault & 0x10 != 0, pGear = modes & 8 != 0, hillHold = ext & 0x04 != 0
        let rpm = Double(b.be(8)) / Double(pairs)
        let v = Double(b.be(4)) / 100, a = b.signedBE(6) / 10
        let faultNames = ["欠压","转把故障","短路","霍尔故障","","过压","堵转","缺相"]
        var out = Reading(motorVoltage: v, current: a, rpm: rpm, reverse: modes & 8 != 0)
        out.values["phaseCurrentSingleA"] = Double(b.be(10))
        out.values["controllerTemperatureC"] = Double(b[3]) - 40
        let motorTemperature = Double(b[15]) - 40
        if abs(Double(b[3]) - Double(b[15])) <= 20 || b[15] >= 40 { out.values["motorTemperatureC"] = motorTemperature }
        out.values["throttleVoltageV"] = Double(b[16]) / 10
        out.values["braking"] = fault & 0x10 != 0 ? 1 : 0
        out.values["tcsEnabled"] = ext & 8 != 0 ? 1 : 0
        out.values["sideStandActive"] = ext & 1 != 0 ? 1 : 0
        out.values["seatBucketActive"] = ext & 2 != 0 ? 1 : 0
        out.values["hdcEnabled"] = ext & 0x20 != 0 ? 1 : 0
        let gear = modes & 3
        out.text["gearText"] = pGear ? "P 档" : (1...3).contains(gear) ? "\(gear) 档" : ""
        out.text["rawFaultCode"] = MotorFrame.code(fault & 0xef, width: 2)
        out.text["faultText"] = MotorFrame.flags(fault, faultNames)
        if out.text["faultText"] != "" { out.text["runtimeStateText"] = "故障" }
        else if braking { out.text["runtimeStateText"] = "制动" }
        else if pGear || hillHold { out.text["runtimeStateText"] = "驻车" }
        return out
    }
}
