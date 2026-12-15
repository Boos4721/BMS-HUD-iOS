import Foundation

final class LandeMotor: MotorWire {
    let interval = 0.28
    func request() -> [UInt8]? {
        // The AA selector requests bus telemetry in SHOW mode.
        [0xc9, 0x14, 2, 0x53, 0x48, 0x4f, 0x57, 0, 0, 0, 0, 0, 0xaa, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x76, 0x0d]
    }
    func length(_ h: MotorFrame) -> Int? { h[0] == 0xc0 ? 24 : 0 }
    func valid(_ b: MotorFrame) -> Bool {
        guard b.bytes.starts(with: [0xc0, 20, 13, 0x59, 0x42]), b[23] == 13 else { return false }
        let xor = b.bytes.prefix(22).reduce(0, ^)
        return xor == b[22] || xor ^ 0xc0 == b[22]
    }
    func receive(_ b: MotorFrame) -> Reading? {
        let v = b.signedBE(5) / 10
        let flags = b[20] >> 2
        var out = Reading(motorVoltage: v, current: b.signedBE(7) / 10, rpm: b.signedBE(14), reverse: flags & 4 != 0)
        out.values["controllerTemperatureC"] = Double(b[16]) - 50
        out.values["externalTemperatureC"] = Double(b[17]) - 50
        out.text["gearText"] = String((b[20] & 3) + 1)
        let modes = ["空闲", "初始化", "启动", "运行", "停止", "刹车", "等待", "故障"]
        out.text["runtimeStateText"] = b[21] < modes.count ? modes[b[21]] : "状态 \(b[21])"
        out.indicators(flags, [0: "remoteControlEnabled", 1: "parked", 3: "sideStandActive", 4: "braking", 5: "theftProtectionEnabled"])
        let fault = b.big32(10)
        out.faults(fault, ["", "发电", "过流", "欠压", "霍尔", "飞车", "过热", "堵转", "转把", "", "", "", "过压",
                           "", "", "", "", "编程中", "磁编码器", "", "", "", "MOS 驱动故障", "主接触器故障", "电源驱动故障", "SPI 通讯故障"], width: 8)
        if fault == 4 && v <= 5 && b[21] == 7 { out.text["faultText"] = "欠压" }
        return out
    }
}

final class DataiMotor: MotorWire {
    let interval = 0.2
    private(set) var notice: String?
    func request() -> [UInt8]? { notice == nil ? [5, 1, 1, 0, 0, 0, 7] : nil }
    func length(_ h: MotorFrame) -> Int? {
        guard h[0] == 1 else { return 0 }
        guard h.count >= 6 else { return nil }
        return h[1] == 5 && h[5] <= 200 ? h[5] + 7 : 0
    }
    func valid(_ frame: MotorFrame) -> Bool { frame.sumValid }
    func receive(_ b: MotorFrame) -> Reading? {
        if b[2] == 3 && b[5] >= 4 {
            if [0x45000100, 0x45000200].contains(b.little32(6)) { notice = "大泰控制器未授权读取，请在原厂应用中确认权限后重连" }
            return nil
        }
        guard b[2] == 2, b.be(3) == 0, b[5] >= 28 else { return nil }
        notice = nil
        let f1 = b.little32(18), f2 = b.little32(22), status = b.little32(26)
        let rpm = Double(b.le(30)), reverse = status & 16 != 0
        let parked = status & 0x68000 != 0
        var out = Reading(motorVoltage: Double(b.le(8)) / 10, current: b.signedLE(10) / 10, rpm: rpm, reverse: reverse)
        out.values["controllerSpeedKmh"] = b.signedLE(6)
        out.values["phaseCurrentSingleA"] = b.signedLE(12) / 10
        out.values["motorTemperatureC"] = b.signedLE(14) / 10
        out.values["mosTemperatureC"] = b.signedLE(16) / 10
        out.values["throttlePercent"] = min(100, Double(b.le(32)))
        out.values["parked"] = parked ? 1 : 0
        let gear = (status >> 10) & 15
        out.text["gearText"] = reverse ? "R" : status & 0x4000 != 0 ? "A" : (1...4).contains(gear) ? String(gear) : "P"
        out.text["runtimeStateText"] = status & 0x80000000 != 0 ? "充电" : parked ? "驻车" : status & 4 != 0 ? "制动" : status & 0x10000 != 0 ? "就绪" : "待机"
        out.indicators(status, [0: "tcsEnabled", 2: "braking", 6: "powerRecoveryActive", 7: "cruiseEnabled",
                                9: "theftProtectionEnabled", 16: "motorEnabled", 19: "seatOccupied", 20: "sideStandActive",
                                21: "hdcEnabled", 31: "charging"])
        let faults = [(0, "硬件过流故障"), (1, "软件过流故障"), (20, "电机过热故障"), (21, "控制器过热故障"),
                      (24, "过压故障"), (25, "低压故障"), (28, "过载故障"), (29, "驱动故障")]
        var labels = faults.compactMap { bit, name in f1 & (1 << bit) != 0 ? name : nil }
        if f2 & 0x100000 != 0 { labels.append("欠压故障") }
        if f2 & 0x200000 != 0 { labels.append("电机堵转") }
        out.text["rawFaultCode"] = f1 | f2 == 0 ? "" : String(format: "F1 0x%08X / F2 0x%08X", UInt32(f1), UInt32(f2))
        out.text["faultText"] = labels.joined(separator: "、")
        return out
    }
}
