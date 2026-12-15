import Foundation

final class LingboMotor: MotorWire {
    let interval = 0.35
    private var calibration: [Int]?
    func startup() -> [[UInt8]] { [[0xaa,0x55,6,0x10,0xb0,0xb1,0xb2,0xb3,0xdb], [0xaa,0x55,2,0x20,0x21]] }
    func request() -> [UInt8]? { [0xaa,0x55,2,0x22,0x23] }
    func length(_ h: MotorFrame) -> Int? { h.aa55Length }
    func valid(_ b: MotorFrame) -> Bool { b.bytes.dropLast().reduce(0, &+) == b[ b.count - 1 ] }
    func receive(_ b: MotorFrame) -> Reading? {
        let command = b[3]
        let p = b.slice(4..<(b.count - 1))
        if command == 0x60 {
            guard p.count >= 11 else { return nil }
            calibration = [p.le(0), p.le(2), p.le(4), p.le(6)]
            return nil
        }
        guard command == 0x62, p.count >= 18 else { return nil }
        func signed(_ raw: Int) -> Double { Double(raw & 0x8000 != 0 ? (raw & 0x3fff) - 0x4000 : raw) }
        let rawRpm = signed(p.le(0)), rpm = abs(rawRpm)
        let fault = p.big32(14), extended = p.count >= 24 ? p.le(20) : nil
        let voltageDivisor = max(calibration?[3] ?? 100, 1)
        let currentDivisor = max(calibration?[2] ?? 50, 1)
        let v = Double(p.le(6)) / Double(voltageDivisor)
        let amps = signed(p.le(8)) / Double(currentDivisor)
        var out = Reading(motorVoltage: v, current: amps, rpm: rpm, reverse: extended.map { $0 & (1 << 5) != 0 } ?? (rawRpm < 0))
        if let phase = calibration?[0], phase > 0 { out.values["phaseCurrentSingleA"] = sqrt(Double(p.little32(2))) * Double(phase) / 1024 }
        out.values["mosTemperatureC"] = Double(p.le(10))
        out.values["motorTemperatureC"] = Double(p.le(12))
        if p.count >= 20 { out.values["throttleVoltageV"] = Double(p.le(18)) / 100 }
        if p.count >= 36 { out.values["weakeningCurrentA"] = signed(p.le(30)) / 10 }
        if let extended {
            out.values["braking"] = extended & 4 == 0 ? 0 : 1
            out.values["cruiseEnabled"] = extended & 2 == 0 ? 0 : 1
            out.values["sideStandActive"] = extended & ((1 << 10) | (1 << 12)) == 0 ? 0 : 1
            out.values["charging"] = extended & (1 << 11) == 0 ? 0 : 1
            out.values["powerRecoveryActive"] = extended & 1 == 0 ? 0 : 1
            out.text["gearText"] = [1: "ECO", 2: "NORMAL", 3: "SPORT"][p.count > 23 ? p[23] & 0x0f : -1] ?? ""
        }
        let direction = out.text["directionText"] ?? "停止"
        let braking = out.values["braking"] == 1
        out.text["runtimeStateText"] = fault != 0 ? "故障" : braking ? "制动" : direction == "倒车" ? "倒车" : direction == "前进" ? "运行" : "待机"
        out.text["rawFaultCode"] = MotorFrame.code(fault, width: 8)
        out.text["faultText"] = MotorFrame.flags(fault, ["电流采样电路故障", "电流采样电路故障", "电流采样电路故障", "EEPROM 中 GUI 参数故障", "MOSFET 故障", "电机缺相", "FOC 运行软件故障", "FOC 引导软件故障", "EEPROM 故障", "控制器过流", "HALL 故障", "GMR 故障", "电机启动失败", "电机堵转", "油门故障", "电机过温保护", "控制器过温保护", "控制器过压", "控制器欠压", "控制器 +15V 故障", "刹车故障", "电机失速", "电机过载", "控制器欠压", "控制器欠压", "电机自学习故障", "电机编码器故障"])
        return out
    }
}

final class ZhikeMotor: MotorWire {
    let interval = 0.5
    func startup() -> [[UInt8]] { [[1,2]] }
    func request() -> [UInt8]? { [0xaa,0x13,0xff,1,0xaa,0x13,0,1] }
    func length(_ h: MotorFrame) -> Int? {
        guard h.count >= 2, h[0] == 0xaa, h[1] == 0x13 else { return 0 }
        return h.count < 67 ? nil : 67
    }
    func valid(_ b: MotorFrame) -> Bool {
        guard b.count == 67 else { return false }
        var sum = 0
        for i in stride(from: 3, to: 66, by: 2) { sum = (sum + b.le(i)) & 0xffff }
        return sum == 0xffff
    }
    func receive(_ b: MotorFrame) -> Reading? {
        func word(_ i: Int) -> Int { b.le(3 + i * 2) }
        func signed(_ i: Int) -> Double { b.signedLE(3 + i * 2) }
        let fw = word(30) & 255, hw = word(29), newer = (26...99).contains(fw)
        let mode = word(20), user = word(21), fault = word(22)
        let rpmScale = fw >= 27 ? 1 : 5.46
        let voltageScale = fw >= 27 ? 10 : (hw % 1000) / 100 == 6 ? 218.453 : 273.0666667
        let rpm = abs(signed(6) / rpmScale)
        let reverse = newer ? user & 4 != 0 : (user >> 8) == 2
        let braking = user & 8 != 0
        let learning = mode & 255 == 6
        var out = Reading(motorVoltage: Double(word(8)) / voltageScale, current: signed(9), rpm: rpm, reverse: reverse)
        out.values["throttleVoltageV"] = Double(word(2)) / 2450
        out.values["controllerTemperatureC"] = signed(18) / 100
        out.values["motorTemperatureC"] = signed(12) / 100
        let gear = newer ? [0: "L", 1: "M", 2: "H", 3: "S", 15: "A"][mode >> 8 & 15] : (user >> 8 == 1 ? [1: "H", 2: "L"][user >> 4 & 3] ?? "M" : "")
        out.text["gearText"] = gear ?? ""
        out.values["braking"] = braking ? 1 : 0
        out.values["selfLearning"] = learning ? 1 : 0
        out.values["theftProtectionEnabled"] = user & 1 != 0 ? 1 : 0
        out.values["motorEnabled"] = user & 1 == 0 ? 1 : 0
        if newer {
            out.values["tcsEnabled"] = user & 0x400 != 0 ? 1 : 0
            out.values["parked"] = user & 0x80 != 0 ? 1 : 0
            out.values["pGearProtectionActive"] = user & 0x20 != 0 ? 1 : 0
            out.values["sideStandActive"] = user & 0x10 != 0 ? 1 : 0
            out.values["cruiseEnabled"] = user & 0x40 != 0 ? 1 : 0
            out.values["powerRecoveryActive"] = user & 0x100 != 0 ? 1 : 0
        }
        out.text["runtimeStateText"] = fault != 0 ? "故障" : learning ? "自学习" : user & 1 != 0 ? "防盗锁定" : braking ? "制动" : rpm > 0 ? "运行" : "待机"
        out.faults(fault, ["过流保护", "母线过压", "母线欠压", "过温", "电机过温", "12V欠压", "12V过压", "传感器故障1", "传感器故障2", "霍尔故障", "电流过大", "堵转保护", "5V欠压", "5V过压", "保留故障", "转把故障"])
        return out
    }
}
