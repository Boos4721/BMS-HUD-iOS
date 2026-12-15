import Foundation

/// Jinghui and Dunen both expose a fixed Modbus input block, with different word ordering.
final class RegisterMotor: MotorWire {
    let jinghui: Bool
    init(jinghui: Bool) { self.jinghui = jinghui }
    var interval: TimeInterval { jinghui ? 0.5 : 0.25 }
    func request() -> [UInt8]? {
        MotorFrame.modbus(jinghui ? [4, 3, 0xa1, 0, 0, 7] : [1, 3, 3, 0xfe, 0, 0x1c])
    }
    func length(_ h: MotorFrame) -> Int? {
        guard h[0] == (jinghui ? 4 : 1) else { return 0 }
        guard h.count >= 3 else { return nil }
        return h[1] == 3 && h[2] == (jinghui ? 14 : 56) ? h[2] + 5 : 0
    }
    func valid(_ frame: MotorFrame) -> Bool { MotorFrame.crc(frame.bytes) == 0 }
    func receive(_ frame: MotorFrame) -> Reading? {
        jinghui ? decodeJinghui(frame) : decodeDunen(frame)
    }
    private func decodeJinghui(_ b: MotorFrame) -> Reading {
        let status = b.be(3)
        let rpm = b.signedBE(5)
        var out = Reading(motorVoltage: Double(b.be(7)) / 10, current: b.signedBE(9) / 10, rpm: rpm)
        out.values["phaseCurrentSingleA"] = b.signedBE(11) / 10
        out.values["mosTemperatureC"] = b.signedBE(13)
        out.values["motorTemperatureC"] = b.signedBE(15)
        out.values["motorEnabled"] = rpm == 0 ? 0 : 1
        out.indicators(status, [1: "braking", 2: "theftProtectionEnabled", 4: "cruiseEnabled"])
        if status & 8 != 0 { out.text["runtimeStateText"] = "堵转" }
        else if status & 2 != 0 { out.text["runtimeStateText"] = "制动" }
        else if status & 4 != 0 { out.text["runtimeStateText"] = "防盗" }
        let labels = ["欠压", "", "", "堵转", "", "", "", "缺相故障", "过温故障", "控制器故障", "过流故障",
                      "MOSFET 故障", "过压故障", "刹车故障", "转把故障", "霍尔故障"]
        out.faults(status & 0xff89 != 0 ? status : 0, labels)
        return out
    }
    private func decodeDunen(_ b: MotorFrame) -> Reading {
        func high(_ slot: Int) -> Double { b.signedBE(5 + slot * 4) }
        func word(_ slot: Int) -> Int { b.be(3 + slot * 4) | b.be(5 + slot * 4) << 16 }
        let status = b.be(11)
        let gear = status & 7
        let reverse = gear == 4 || status & 0x100 != 0 || high(0) < 0
        let parked = gear == 0 || status & 0x80 != 0
        var out = Reading(motorVoltage: high(2), current: high(9), rpm: high(0), reverse: reverse)
        out.values["phaseCurrentSingleA"] = high(3)
        out.values["mosTemperatureC"] = high(4)
        out.values["motorTemperatureC"] = high(5)
        out.values["throttleVoltageV"] = Double(b[16]) * 5 / 256
        out.text["gearText"] = [0: "P 档", 2: "D 档", 4: "R 档"][gear] ?? "未知 \(gear)"
        out.text["speedModeText"] = ["低速", "中速", "高速", "未知"][(status >> 3) & 3]
        if status & 0x8000 != 0 { out.text["runtimeStateText"] = "充电" }
        else if parked { out.text["runtimeStateText"] = "驻车" }
        else if status & 0x40 != 0 { out.text["runtimeStateText"] = "制动" }
        out.values["parked"] = parked ? 1 : 0
        out.indicators(status, [6: "braking", 11: "cruiseEnabled", 12: "theftProtectionEnabled",
                                13: "seatBucketActive", 14: "sideStandActive", 15: "charging"])
        let warning = word(13) != 0 ? word(13) : word(12)
        let warnings = [1: "过流", 2: "超速", 3: "过压", 4: "钥匙电欠压", 5: "MOS 驱动电压异常", 6: "5V 电压异常",
                        7: "角度信号断线", 8: "电机类故障", 9: "电流闭环失败", 10: "欠压", 11: "控制器温度高",
                        12: "电机过温", 13: "电流传感器异常", 14: "角度干扰", 15: "转把超限", 16: "转把未复位",
                        17: "电机堵转", 18: "BMS 故障", 19: "BMS 通讯断", 21: "刹车信号异常", 23: "用户参数异常",
                        24: "厂家参数异常", 31: "未做自学习", 33: "学习失败", 98: "程序校验失败", 99: "型号校验失败"]
        out.text["rawFaultCode"] = warning == 0 ? "" : String(warning)
        out.text["faultText"] = warning == 0 ? "" : warnings[warning] ?? "未知告警 \(warning)"
        return out
    }
}
