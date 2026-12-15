import Foundation

final class AusiMotor: MotorWire {
    let interval=1.0
    private var pending=[UInt8](), message=[UInt8](), expected=0, heartbeat=0
    func reset(){pending=[];message=[];expected=0;heartbeat=0}
    func startup()->[[UInt8]]{frame([1,0x1f,1,0x41,0x55,2,0,7])}
    func request()->[UInt8]? {let s=heartbeat&255,previous=s==0 ? 0:s-1;heartbeat=(s+1)&255;return frame([1,1,UInt8(s),UInt8(previous),0,0,0,0]).first}
    func length(_ h:MotorFrame)->Int?{guard h[0]==0xaa else{return 0};guard h.count>=2 else{return nil};let n=h[1]+2;return (6...24).contains(n) ? n : 0}
    func valid(_ b:MotorFrame)->Bool {b.count>=6 && MotorFrame.crc(b.bytes.dropFirst().dropLast(2))==b.le(b.count-2)}
    func receive(_ b:MotorFrame)->Reading? {
        let seq=b[2];if seq==0{message=Array(b.bytes.dropFirst(4).dropLast(2));expected=1}else if seq==expected{message+=b.bytes.dropFirst(4).dropLast(2);expected=(expected+1)&255}else{message=[];expected=0;return nil}
        if b[3]&2 != 0{return nil}
        let p=message;message=[];expected=0;guard p.count>=44,p[1]==1 else{return nil}
        let f=u32(p,4),run=u32(p,24),io=u32(p,28),signedRpm=Double(le(p,12)-20000),validCurrent=io&(1<<22) != 0
        let decodedCurrent=Double(le(p,10))*0.1-1500,decodedPhase=Double(le(p,14))*0.1-3000,weak=Double(le(p,16))*0.1-3000
        let low=run&65535,high=(run>>16)&65535,gear=low&15,braking=low&(1<<7) != 0
        let fault=MotorFrame.flags(f,["软件故障","FOC 超时","故障#2","过压保护","欠压保护","母线电流传感器故障","母线过流保护","V相电流传感器故障","W相电流传感器故障","相线断路故障","相线短路故障","相线过流故障","刹车故障","MOS温度传感器故障","MOS过温保护","电机霍尔故障","电机过温停机","电机温度过温保护","油门故障","堵转保护","控制器5V电源异常","控制器15V电源异常","控制器MOS异常","学习故障","角度故障","风扇故障"])
        let v=Double(le(p,8))*0.1,a=validCurrent ? decodedCurrent:nil
        var out=Reading(motorVoltage:v,current:a,rpm:abs(signedRpm),reverse:gear==6 || signedRpm<0)
        if validCurrent {out.values["phaseCurrentSingleA"]=decodedPhase;out.values["weakeningCurrentA"]=weak}
        out.values["decodedBusCurrentA"]=decodedCurrent;out.values["decodedPhaseCurrentA"]=decodedPhase;out.values["decodedWeakeningCurrentA"]=weak;out.values["currentDataValid"]=validCurrent ? 1:0
        out.values["mosTemperatureC"]=Double(le(p,18))*0.1-60;out.values["motorTemperatureC"]=Double(le(p,20))*0.1-60;out.values["throttleVoltageV"]=Double(le(p,22))*0.01;out.values["controllerSupplyVoltageV"]=Double(sle(p,36))*0.01
        out.text["gearText"]=["P","N","1","2","3","S","R"].indices.contains(gear) ? ["P","N","1","2","3","S","R"][gear]:String(gear)
        if low&16 != 0 {out.text["runtimeStateText"]="关机"} else if fault != "" {out.text["runtimeStateText"]="故障"} else if braking {out.text["runtimeStateText"]="制动"}
        out.values["braking"]=braking ? 1:0;out.values["tcsEnabled"]=high&(1<<3) != 0 ? 1:0;out.values["selfLearning"]=gear==10 || low>>12&15>0 ? 1:0;out.values["motorEnabled"]=low&16==0 ? 1:0
        out.values["sideStandActive"]=high&2 != 0 ? 1:0;out.values["charging"]=high&4 != 0 ? 1:0;out.values["cruiseEnabled"]=high&(1<<10) != 0 ? 1:0;out.values["powerRecoveryActive"]=high&1 != 0 ? 1:0
        out.text["rawFaultCode"]=MotorFrame.code(f,width:8);out.text["faultText"]=fault
        return out
    }
    private func frame(_ p:[UInt8])->[[UInt8]]{p.chunked(into:18).enumerated().map{idx,part in var b=[UInt8(0xaa),UInt8(part.count+4),UInt8(idx),UInt8((idx+1)*18<p.count ? 0x33:0x31)]+part;let c=MotorFrame.crc(b.dropFirst());b += [UInt8(c&255),UInt8(c>>8)];return b}}
}

final class YanxinMotor:MotorWire {
    let interval=1.0
    private let passwordBytes:[UInt8]
    private var pending=[UInt8](),message=[UInt8](),expected=0,sequence=0,ready=false,handshakeIndex=0,waitTicks=0
    private(set) var notice:String?
    init(password:String){
        let printable=password.unicodeScalars.filter{(0x20...0x7e).contains(Int($0.value))}.prefix(4)
        passwordBytes=Array(printable.map{UInt8($0.value)})+[UInt8](repeating:0,count:4-printable.count)
    }
    func reset(){pending=[];message=[];expected=0;sequence=0;ready=false;handshakeIndex=0;waitTicks=0;notice=nil}
    func startup()->[[UInt8]]{[handshake()]}
    func request()->[UInt8]?{
        if ready {let old=sequence;sequence=(sequence+1)&255;return wrap([1,1,UInt8(sequence),UInt8(old),0,0,0,0])}
        waitTicks += 1
        guard waitTicks >= 4 else{return nil}
        waitTicks=0;handshakeIndex=(handshakeIndex+1)%ATTEMPTS.count
        return handshake()
    }
    func length(_ h:MotorFrame)->Int?{guard h[0]==0xaa else{return 0};guard h.count>=2 else{return nil};return h[1]>=5 ? h[1]+2:0}
    func valid(_ b:MotorFrame)->Bool{b.count>=7 && b.count==b[1]+2 && MotorFrame.crc(b.bytes.dropFirst().dropLast(2))==b.le(b.count-2)}
    func receive(_ b:MotorFrame)->Reading?{if b[2]==0{message=[];expected=0};guard b[2]==expected else{message=[];expected=0;return nil};message+=b.bytes.dropFirst(4).dropLast(2);expected=(expected+1)&255;if b[3]&2 != 0{return nil};let p=message;message=[];expected=0;guard p.count>=2,p[0]==1 else{return nil};let cmd=p[1];if cmd==0x0f||cmd==0x1f{ready=true;return nil};guard cmd==1,p.count>=40 else{return nil};ready=true
        let fault=u32(p,4),run=u32(p,24),io=u32(p,28),validCurrent=io&(1<<22) != 0,raw=Double(le(p,10))/10-1500,phase=Double(le(p,14))/10-3000,weak=Double(le(p,16))/10-3000,rpm=Double(le(p,12)-20000),w1=run&65535,w2=run>>16,gear=w1&15,braking=w1&0x80 != 0 || w2&0x8000 != 0,charging=w2&4 != 0,v=Double(le(p,8))/10
        var out=Reading(motorVoltage:v,current:validCurrent ? raw:nil,rpm:rpm)
        out.values["currentDataValid"]=validCurrent ? 1:0;out.values["decodedBusCurrentA"]=raw;out.values["decodedPhaseCurrentA"]=phase;out.values["decodedWeakeningCurrentA"]=weak
        if validCurrent{out.values["phaseCurrentSingleA"]=phase;out.values["weakeningCurrentA"]=weak}
        out.values["mosTemperatureC"]=Double(le(p,18))/10-60;out.values["motorTemperatureC"]=Double(le(p,20))/10-60;out.values["throttleVoltageV"]=Double(le(p,22))/100;out.values["controllerSupplyVoltageV"]=Double(sle(p,36))/100
        out.text["gearText"]=gear>=2&&gear<=6 ? "\(gear) 档" : [1:"推车",7:"应急",8:"HHC",9:"防盗",10:"学习中",11:"校准",12:"诊断"][gear] ?? "未知"
        if w1&16 != 0{out.text["runtimeStateText"]="关机"}else if charging{out.text["runtimeStateText"]="充电"}else if braking{out.text["runtimeStateText"]="制动"}
        out.values["braking"]=braking ? 1:0;out.values["motorEnabled"]=w1&16==0 ? 1:0;out.values["tcsEnabled"]=w2&8 != 0 ? 1:0;out.values["sideStandActive"]=w2&2 != 0 ? 1:0;out.values["seatOccupied"]=w2&0x4000==0 ? 1:0;out.values["speedLimited"]=w2&0x20 != 0 ? 1:0;out.values["cruiseEnabled"]=w2&0x400 != 0 ? 1:0;out.values["charging"]=charging ? 1:0;out.values["powerRecoveryActive"]=w2&1 != 0 ? 1:0;out.values["hdcEnabled"]=w2&0x10 != 0 ? 1:0
        out.text["rawFaultCode"]=MotorFrame.code(fault,width:8);out.text["faultText"]=MotorFrame.flags(fault,Array(repeating:"控制器故障",count:32));return out
    }
    private func handshake()->[UInt8]{let attempt=ATTEMPTS[handshakeIndex];return wrap([1,attempt.command]+passwordBytes+[UInt8(attempt.customer>>8),UInt8(attempt.customer&0xff)])}
    private func wrap(_ payload:[UInt8])->[UInt8]{var f=[UInt8(0xaa),UInt8(payload.count+4),0,0x31]+payload;let c=MotorFrame.crc(f.dropFirst());f += [UInt8(c&255),UInt8(c>>8)];return f}
    private let ATTEMPTS=[(customer:0,command:UInt8(0x1f)),(customer:0,command:UInt8(0x0f)),(customer:1,command:UInt8(0x1f)),(customer:1,command:UInt8(0x0f)),(customer:2,command:UInt8(0x1f)),(customer:2,command:UInt8(0x0f)),(customer:3,command:UInt8(0x1f)),(customer:3,command:UInt8(0x0f)),(customer:4,command:UInt8(0x1f)),(customer:4,command:UInt8(0x0f))]
}
