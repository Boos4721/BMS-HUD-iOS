import Foundation

public enum Role: String, CaseIterable, Identifiable, Sendable, Codable {
    case battery, motor
    public var id: Self { self }
    public var title: String { self == .motor ? "控制器" : "电池" }
    public var profiles: [String: String] {
        switch self {
        case .battery:
            ["ant":"蚂蚁", "jk":"极空", "daly":"达锂", "yybms":"彦阳", "jbd":"嘉佰达", "mtxny":"明唐",
             "lanbao":"蓝宝计量", "fengrui":"峰锐计量", "luxing":"陆行计量", "baolian":"保锂安", "huajiyuan":"华集源", "tianneng":"天能"]
        case .motor:
            ["jiazhou":"甲胄动力", "apt":"APT", "ausi":"AUSI 玉铖", "yuanqu":"远驱", "dunen":"顿恩", "zhike":"智科",
             "lingbo":"凌博", "lande":"蓝德", "lanshi":"蓝石", "datai":"大泰", "yanxin":"雁鑫", "suniu":"速牛",
             "xiaohao":"小号", "metis":"美蒂斯", "geruite":"格锐特调", "jinghui":"晶汇"]
        }
    }
    public func suggest(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return nil }
        if self == .motor {
            if name.range(of: #"^(jz([0-9 _-]|$)|ds1[0-9]([ _-]|$)|e[23][0-9]{2}([ _-]|max|promax|$))|甲胄|jiazhou"#, options: .regularExpression) != nil { return "jiazhou" }
            for (prefix, key) in [("lbmc", "lingbo"), ("mds", "metis"), ("b&q", "geruite"), ("ldjn", "jinghui")] where name.hasPrefix(prefix) { return key }
        }
        return profiles.keys.sorted().first { name.hasPrefix($0) || name.contains(profiles[$0]!.lowercased()) }
    }
}

public struct Channel: Sendable, Equatable {
    public struct Endpoint: Sendable, Equatable {
        public let service: String
        public let uuid: String
        public let notify: Bool
        public let write: Bool
        public let fast: Bool
        public init(_ service: String, _ uuid: String, notify: Bool, write: Bool, fast: Bool) {
            self.service = service.lowercased()
            self.uuid = uuid.lowercased()
            self.notify = notify
            self.write = write
            self.fast = fast
        }
        var writable: Bool { write || fast }
    }
    public let output: Int
    public let inputs: [Int]
    public let bootstrap: Int?
    public let withoutResponse: Bool

    /// Returns indices in discovery order. Never fall through to a firmware update service.
    public static func select(_ all: [Endpoint], profile: String, antChannel: String = "ffe1") -> Channel? {
        let blocked = ["fe59", "8ec90001", "8ec90002", "1800", "1801"]
        let reject = Set(all.filter { e in blocked.contains { e.service.hasPrefix($0) || e.uuid.hasPrefix($0) } }.map(\.service))
        let indices = all.indices.filter { !reject.contains(all[$0].service) }
        if profile == "ant" && ["fff3-fff4", "fff5-fff6"].contains(antChannel) {
            let parts = antChannel.split(separator: "-").map(String.init)
            guard let w = indices.first(where: { all[$0].uuid == parts[0] && all[$0].writable }),
                  let n = indices.first(where: { all[$0].uuid == parts[1] && all[$0].notify }) else { return nil }
            return Channel(output: w, inputs: [n], bootstrap: nil, withoutResponse: !all[w].write)
        }
        let favored: [String]
        switch profile {
        case "daly", "datai", "geruite", "lingbo": favored = ["fff0"]
        case "suniu", "jbd": favored = ["ff00"]
        case "mtxny": favored = ["fa00", "180f"]
        case "fengrui": favored = ["ae30"]
        case "baolian", "huajiyuan": favored = ["00010203-0405-0607-0809-0a0b0c0dffe0", "fee7", "ff00"]
        case "lanshi": favored = ["00002760", "01ff0100"]
        case "xiaohao": favored = ["fff0", "6e400001", "fe400001"]
        case "jiazhou", "dunen", "metis": favored = []
        default: favored = ["ffe0"]
        }
        var seen = Set<String>()
        let services = indices.map { all[$0].service }.filter { seen.insert($0).inserted }
        func priority(_ s: String) -> Int { favored.firstIndex(where: { s.hasPrefix($0) }) ?? 99 }
        for service in services.sorted(by: { priority($0) < priority($1) }) {
            let ids = indices.filter { all[$0].service == service }
            let ns = ids.filter { all[$0].notify }
            let ws = ids.filter { all[$0].writable }
            guard var w = ws.first, var n = ns.first else { continue }
            var bootstrap: Int?
            var multi = false
            func pair(_ rx: String, _ tx: String) -> Bool {
                guard let a = ns.first(where: { all[$0].uuid.hasPrefix(rx) }),
                      let b = ws.first(where: { all[$0].uuid.hasPrefix(tx) }) else { return false }
                n = a
                w = b
                return true
            }
            switch profile {
            case "datai", "geruite", "lingbo", "daly": _ = pair("fff1", "fff2")
            case "jbd", "suniu": _ = pair("ff01", "ff02")
            case "ant", "jk": _ = pair("ffe1", "ffe1")
            case "yybms", "lanbao", "luxing": _ = pair("ffe1", "ffe2")
            case "tianneng": _ = pair("ffe2", "ffe1")
            case "fengrui": _ = pair("ae02", "ae01")
            case "baolian", "huajiyuan":
                if service == "fee7" { _ = pair("36f6", "36f5") }
                if service == "ff00" && pair("ff01", "ff02") && ns.contains(where: { all[$0].uuid == "ff03" }) {
                    multi = true
                    bootstrap = ws.first { all[$0].uuid == "ff01" }
                }
                if service.hasPrefix("00010203") {
                    let prefix = String(service.dropLast())
                    _ = profile == "baolian" ? pair(prefix+"1", prefix+"2") : pair(prefix+"2", prefix+"1")
                }
            case "apt", "jinghui":
                if let index = ws.first(where: { all[$0].notify }) { n = index; w = index }
            case "dunen": multi = true; w = ws.last(where: { all[$0].write }) ?? w
            case "yanxin", "ausi": w = ws.last ?? w; n = ns.last ?? n
            case "zhike":
                w = ws.first { all[$0].uuid == "ffe1" } ?? w
                bootstrap = ws.first { all[$0].uuid == "ffe2" }
            case "lanshi": _ = pair("00002760-08c2-11e1-9073-0e8ac72e0002", "00002760-08c2-11e1-9073-0e8ac72e0001")
            case "xiaohao":
                guard pair("fff2", "fff1") || pair("6e400003", "6e400002") || pair("fe400003", "fe400002") else { continue }
            default: break
            }
            let fast = ["jiazhou", "jk", "jbd", "tianneng", "lande", "datai", "geruite", "ausi"].contains(profile)
            return Channel(output: w, inputs: multi ? ns : [n], bootstrap: bootstrap, withoutResponse: all[w].fast && (fast || !all[w].write))
        }
        return nil
    }
}
