import Foundation

/// Own one instance per connected controller. Call reset before a new GATT session.
public final class MotorDecoder: ControllerProtocol {
    private var wire: (any MotorWire)?
    private var jiazhou: Jiazhou?
    private var stream = MotorStream()
    private let profile: String
    private let password: String

    public init(profile: String, password: String = "") {
        self.profile = profile.lowercased()
        self.password = password
        reset()
    }
    public var pollInterval: TimeInterval { jiazhou?.pollInterval ?? wire?.interval ?? 1 }
    public var startDelay: TimeInterval {
        switch profile {
        case "xiaohao": 1
        case "apt", "yuanqu": 0.5
        default: 0
        }
    }
    public var notice: String? {
        if let jiazhou { return jiazhou.notice }
        return wire == nil ? "未选择兼容的控制器协议" : wire?.notice
    }
    public func reset() {
        stream = MotorStream()
        jiazhou = nil
        if profile == "jiazhou" {
            wire = nil
            jiazhou = Jiazhou()
            return
        }
        wire = switch profile {
        case "apt": AptMotor()
        case "ausi": AusiMotor()
        case "yuanqu": YuanquMotor()
        case "dunen", "jinghui": RegisterMotor(jinghui: profile == "jinghui")
        case "zhike": ZhikeMotor()
        case "lingbo": LingboMotor()
        case "lande": LandeMotor()
        case "lanshi": LanshiMotor()
        case "datai": DataiMotor()
        case "yanxin": YanxinMotor(password: password)
        case "suniu": SuniuMotor()
        case "xiaohao": XiaohaoMotor(password: password)
        case "metis": MetisMotor()
        case "geruite": GeruiteMotor(password: password)
        default: nil
        }
    }
    public func initialCommands() -> [[UInt8]] { wire?.startup() ?? [] }
    public func poll() -> [[UInt8]] {
        if let jiazhou { return jiazhou.poll() }
        return wire?.request().map { [$0] } ?? []
    }
    public func ingest(_ bytes: [UInt8]) -> [Reading] {
        if let jiazhou { return jiazhou.ingest(bytes) }
        guard let wire else { return [] }
        return stream.feed(bytes, codec: wire)
    }
}
