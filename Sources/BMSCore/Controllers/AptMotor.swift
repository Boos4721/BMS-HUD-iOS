import Foundation

final class AptMotor: MotorWire {
    let interval = 0.2
    private var buffer = [UInt8]()
    private var variant = 0
    private var probe = 0
    private var stage = 0
    private var attempts = 0
    private var legacyGearEncoding = LegacyGearEncoding.unknown
    private var lastLegacy: [UInt8] = [0xfd,0x48,0x55]
    func request() -> [UInt8]? {
        if variant == 2 { return build(0x24,1,31) }
        if variant == 1 { return lastLegacy }
        defer { probe = (probe + 1) % 37 }
        switch probe {
        case 0..<9: lastLegacy = [0xfd,0x48,0x55]; return lastLegacy
        case 9..<18: return probe & 1 == 1 ? build(0x22,0x0a,42) : build(0x24,1,31)
        case 18..<28: lastLegacy = [0xfd,0x48,0x60]; return lastLegacy
        default: lastLegacy = [0xfd,0x48,0x56]; return lastLegacy
        }
    }
    func length(_ h: MotorFrame) -> Int? {
        if h[0] == 0xdf { return h.count < 32 ? nil : 32 }
        guard h[0] == 0xa8 else { return 0 }
        guard h.count >= 6 else { return nil }
        return h[5] <= 128 ? h[5] + 8 : 0
    }
    func valid(_ b: MotorFrame) -> Bool {
        guard b.count >= 8 else { return false }
        if b[0] == 0xdf { return b.count == 32 }
        guard b[0] == 0xa8, b.count == b[5] + 8 else { return false }
        let sum = b.bytes.dropFirst().dropLast(2).reduce(0) { ($0 + Int($1)) & 255 }
        return CHECK_T[sum] == b[b.count-2] && CHECK_R[255-sum] == b[b.count-1]
    }
    func receive(_ b: MotorFrame) -> Reading? {
        if b[0] == 0xdf { variant = 1; return legacy(b) }
        variant = 2
        guard b[3] == 0x24, b[4] == 1, b[5] >= 19 else { return nil }
        let status = b.le(19), fault = b.le(21), rpm = b.signedLE(10)
        let v = Double(b.le(6)) / 10, a = b.signedLE(8) / 10
        var out = Reading(motorVoltage: v, current: a, rpm: rpm, reverse: status & 4 != 0)
        out.values["phaseCurrentPeakA"] = Double(b.le(14)) / 10
        out.values["controllerTemperatureC"] = Double(b[12]) - 55
        out.values["motorTemperatureC"] = Double(b[13]) - 55
        out.values["throttleVoltageV"] = Double(b.le(16)) / 100
        out.text["gearText"] = status & 1 != 0 ? "P" : String(b[18] & 15)
        out.text["directionText"] = status & 4 != 0 ? "倒车" : status & 2 != 0 ? "前进" : "停止"
        out.text["runtimeStateText"] = [0:"空闲",1:"启动",2:"参数设置",3:"运行",4:"停止",5:"等待",6:"故障"][b[18] >> 4] ?? "状态 \(b[18] >> 4)"
        out.indicators(status, [3:"theftProtectionEnabled",4:"braking",5:"sideStandActive",6:"cruiseEnabled",7:"chargeProtectionActive",8:"selfLearning",9:"parked",10:"tcsEnabled",11:"speedLimited"])
        let names = ["霍尔故障","硬件过流","相过流","过压","欠压","转把故障","控制器过温","电机过温","堵转保护","缺相保护","MOSFET故障","相传感器偏置故障","母线传感器偏置故障","控制器温度传感器故障","电机温度传感器故障"]
        let historicalFault = b[5] >= 29 ? b.le(33) : 0
        out.text["rawFaultCode"] = [fault, historicalFault].enumerated().compactMap { index, code in
            guard code != 0 else { return nil }
            return (index == 0 ? "当前 " : "历史 ") + MotorFrame.code(code)
        }.joined(separator: " / ")
        out.text["faultText"] = MotorFrame.flags(fault,names).replacingOccurrences(of: "、", with: "；")
        if b[5] >= 27 { out.values["weakeningCurrentA"] = b.signedLE(31) / 10 }
        return out
    }
    private func build(_ cmd:Int,_ sub:Int,_ length:Int)->[UInt8] {
        var frame:[UInt8] = [0xa8,2,1,UInt8(cmd),UInt8(sub),UInt8(length),0,0]
        let sum = frame.dropFirst().prefix(5).reduce(0){($0+Int($1))&255}
        frame[6] = CHECK_T[sum]; frame[7] = CHECK_R[255-sum]; return frame
    }
    private func legacy(_ b:MotorFrame)->Reading {
        let v = Double(b.le(2))/100, a = Double((b.le(4)&0x8000 != 0 ? -(b.le(4)&0x7fff):b.le(4)))/10
        let rpm = Double((b.le(6)&0x8000 != 0 ? -(b.le(6)&0x7fff):b.le(6)))
        var out = Reading(motorVoltage:v,current:a,rpm:rpm)
        out.values["controllerTemperatureC"] = Double(b[8])-10
        out.values["motorTemperatureC"] = Double(b[12])*2
        let throttle = Double(b.le(15)) / 10_000
        if (0...6.5).contains(throttle) { out.values["throttleVoltageV"] = throttle }
        let fault = b.le(19), hist = b.le(10)
        out.text["rawFaultCode"] = [fault, hist].enumerated().compactMap { index, code in
            guard code != 0 else { return nil }
            return (index == 0 ? "当前 " : "历史 ") + MotorFrame.code(code)
        }.joined(separator: " / ")
        let labels = [3:"油门故障",4:"电机过温",5:"霍尔故障",8:"堵转保护",9:"过载",10:"MOS 过流",11:"MOS 过温",12:"欠压",13:"过压",14:"霍尔故障"]
        out.text["faultText"] = labels.filter{fault & (1 << $0.key) != 0}.map(\.value).joined(separator:"、")
        let controlStatus = b[9], ioStatus = b[17], motorStatus = b[18]
        out.values["selfLearning"] = controlStatus & 0x20 != 0 ? 1:0
        out.values["braking"] = controlStatus & 8 != 0 || ioStatus & 4 != 0 ? 1:0
        out.values["motorEnabled"] = motorStatus & (0x40 | 0x10) != 0 ? 1:0
        let rawGear = b[30]
        if (1...2).contains(rawGear) { legacyGearEncoding = .direct }
        if (4...5).contains(rawGear) { legacyGearEncoding = .offsetByTwo }
        let gear: Int? = switch legacyGearEncoding {
        case .direct: rawGear == 0 ? nil : rawGear <= 3 ? rawGear : nil
        case .offsetByTwo: (1...3).contains(rawGear - 2) ? rawGear - 2 : nil
        case .unknown: (1...3).contains(rawGear) ? rawGear : nil
        }
        out.text["gearText"] = gear.map(String.init) ?? ""
        let forward = controlStatus & 0x80 != 0 || ioStatus & 0x40 != 0
        let backward = controlStatus & 0x40 != 0 || ioStatus & 0x20 != 0
        out.text["directionText"] = backward ? "倒车" : forward || gear != nil ? "前进" : "停止"
        out.text["runtimeStateText"] = legacyRuntime(motorStatus, fault: fault, rpm: rpm, current: a)
        return out
    }
    private func legacyRuntime(_ status: Int, fault: Int, rpm: Double, current: Double) -> String {
        if fault != 0 || status & 0x02 != 0 { return "故障" }
        if status & 0x10 != 0 { return "运行" }
        if status & 0x40 != 0 { return "启动" }
        if status & 0x20 != 0 { return "参数设置" }
        if status & 0x08 != 0 { return "停止" }
        if status & 0x04 != 0 { return "等待" }
        if status & 0x80 != 0 { return "空闲" }
        return abs(rpm) > 0 || abs(current) > 0.1 ? "运行" : "待机"
    }
    private enum LegacyGearEncoding { case unknown, direct, offsetByTwo }
    private let CHECK_T = Array(motorHex("B3A5C4336C620F0A057F45028DD99D0C7F13FD00A2E805922EBF4F833080F5142FA754C01097102A37305955EFA36C130C855CC0CF23122F091692E5831781859E14E48C37832B3ECDF66EE1E6EFF628AEF6FFF2E2EABC35EC959C345082CCF94613FDFFA8CE672F0FF80E0D3A654434AF8E6F00A4E40C8A1F64F4D95D6CDE5671CD26812D21CDE3455FC043B2AC5D1D55743350DDBA0917EAAC223A727BC0866569E77A8C246343B7520DEB176D49CDE9D1D34C5413BCC49595AFC15957796F6A10C8528E7E3337ADFA7B6B314F112AB2CCD85AD3982B7A674622D5D9A911FBCAEA5271FBD745A86E7E942CC8FBBC1EFA8EC9E420F1601FA9E803DDB9199111"))
    private let CHECK_R = Array(motorHex("27CB0599076D96BC578C4AADA09E8FAF6820BC4F562D5199974F808B7F95EDCA74E6B3940894A7F66534E03FEEAE77B423908B85C5A888003BD1A905350DBCBA8FD4267F78AC2625D3FA5E5ADD188F6811A7A4204927F21025C5BEFDB073FF8D413E6643A0DC9CB06A85CBE8B7055F34F90E0E0628D215321CD1C55A3AF03FAA52CC7CC6C84D9001F27E2FD0C29C707EA56DD121AAD27BCCE7A0C80619AC037B8A256FF238278A7F338C92FA470649AFDB6BF657194FAC484FD8CEE895CED367B1F247AE37911292F558FD4E8D6A723064B08392BB702F0C1C22E0E8F87F37D68EDA0CE10EB3B1A2FF8A77B4DEF1746808E583B9DA5E8B82162505EE88E6B830"))
}
