import Foundation
import CoreBluetooth
import Observation
import BMSCore

struct NearbyPeripheral: Identifiable {
    var id: UUID { peripheral.identifier }
    let peripheral: CBPeripheral
    let name: String
    let rssi: Int
    let suggestion: String?
}

@MainActor @Observable final class BluetoothService: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private(set) var bluetoothState: CBManagerState = .unknown
    private(set) var nearby: [Role: [NearbyPeripheral]] = [.battery: [], .motor: []]
    private(set) var connected: [Role: String] = [:]
    private(set) var notices: [Role: String] = [.battery: "未连接", .motor: "未连接"]
    private let hub: TelemetryHub
    private var central: CBCentralManager!
    private(set) var scanRole: Role?
    private var scanTimer: Task<Void, Never>?
    private var settings = UserSettings()
    private var sessions: [Role: Session] = [:]
    private final class Session {
        let role: Role
        let profile: String
        let peripheral: CBPeripheral
        let decoder: any DeviceProtocol
        var endpoints = [Channel.Endpoint]()
        var channel: Channel?
        var notified = Set<String>()
        var expectedCharacteristicServices = 0
        var completedCharacteristicServices = 0
        var channelSelectionStarted = false
        var epoch = UUID()
        var queued = [[UInt8]]()
        var peakValues = [String: Double]()
        var startupTimer: Task<Void, Never>?
        var flowTimer: Task<Void, Never>?
        var pollTimer: Task<Void, Never>?
        var watchdog: Task<Void, Never>?
        var connectedAt: Date?
        var hasTelemetry = false
        var telemetryWatchdog: TelemetryWatchdog
        init(role: Role, profile: String, peripheral: CBPeripheral, decoder: any DeviceProtocol) {
            self.role = role; self.profile = profile; self.peripheral = peripheral; self.decoder = decoder
            telemetryWatchdog = TelemetryWatchdog(timeout: profile == "jiazhou" ? 4 : 12)
        }
    }

    init(hub: TelemetryHub) {
        self.hub = hub
        super.init()
        let bundleID = Bundle.main.bundleIdentifier ?? "com.boos4721.bmshud"
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: bundleID + ".ble"])
    }
    func configure(_ settings: UserSettings) { self.settings = settings }
    func scan(_ role: Role) {
        if let previous = scanRole { stopScan(previous) }
        guard bluetoothState == .poweredOn else {
            switch bluetoothState {
            case .unsupported: notices[role] = "当前设备不支持蓝牙"
            case .unauthorized: notices[role] = "请在系统设置中允许蓝牙访问"
            default: notices[role] = "请先打开蓝牙"
            }
            return
        }
        scanRole = role
        nearby[role] = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        notices[role] = "正在扫描附近设备"
        scanTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.scanRole == role else { return }
            self.stopScan(role)
            self.notices[role] = self.nearby[role]?.isEmpty == false ? "选择一个设备连接" : "未发现设备，请靠近车辆后重试"
        }
    }
    func stopScan(_ role: Role) {
        guard scanRole == role else { return }
        scanTimer?.cancel()
        scanTimer = nil
        central.stopScan()
        scanRole = nil
        notices[role] = "已停止扫描"
    }
    func connect(_ item: NearbyPeripheral, role: Role) {
        disconnect(role)
        let profile = role == .battery ? settings.batteryProfile : settings.controllerProfile
        let decoder: any DeviceProtocol = role == .battery
            ? BatteryDecoder(profile: profile, matchCode: settings.batteryMatchCode, channel: settings.batteryChannel, deviceName: item.name)
            : MotorDecoder(profile: profile, password: SecretStore.load("\(profile).password"))
        let session = Session(role: role, profile: profile, peripheral: item.peripheral, decoder: decoder)
        sessions[role] = session
        UserDefaults.standard.set(item.id.uuidString, forKey: Self.savedPeripheralKey(for: role))
        item.peripheral.delegate = self
        notices[role] = "正在连接 \(item.name)"
        central.connect(item.peripheral)
    }
    func disconnect(_ role: Role) {
        stopScan(role)
        nearby[role] = []
        guard let s = sessions.removeValue(forKey: role) else { hub.clear(role); return }
        s.epoch = UUID(); s.flowTimer?.cancel(); s.pollTimer?.cancel(); s.startupTimer?.cancel(); s.watchdog?.cancel()
        if s.peripheral.state != .disconnected { central.cancelPeripheralConnection(s.peripheral) }
        connected.removeValue(forKey: role)
        notices[role] = "已断开"
        hub.clear(role)
    }
    func retry(_ role: Role) {
        if let peripheralID = savedPeripheralID(for: role) ?? hubID(role),
           let peripheral = central.retrievePeripherals(withIdentifiers: [peripheralID]).first {
            let profile = role == .battery ? settings.batteryProfile : settings.controllerProfile
            connect(.init(peripheral: peripheral, name: peripheral.name ?? "车辆设备", rssi: 0, suggestion: profile), role: role)
        } else { scan(role) }
    }
    func id(_ role: Role) -> UUID? { sessions[role]?.peripheral.identifier }
    func telemetryStatus(_ role: Role) -> TelemetryWatchdog.Status { sessions[role]?.telemetryWatchdog.status ?? .waiting }
    func peakValues(_ role: Role) -> [String: Double] { sessions[role]?.peakValues ?? [:] }
    private func hubID(_ role: Role) -> UUID? { role == .battery ? hub.batteryID : hub.controllerID }
    private static func savedPeripheralKey(for role: Role) -> String { "ble.device.\(role.rawValue)" }
    private func savedPeripheralID(for role: Role) -> UUID? {
        UserDefaults.standard.string(forKey: Self.savedPeripheralKey(for: role)).flatMap(UUID.init(uuidString:))
    }
    func managerDidUpdate(_ central: CBCentralManager) { bluetoothState = central.state }
    func centralManagerDidUpdateState(_ central: CBCentralManager) { managerDidUpdate(central) }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else { return }
        for p in restored where p.state == .connected {
            guard let role = Role.allCases.first(where: { savedPeripheralID(for: $0) == p.identifier }),
                  sessions[role] == nil else { continue }
            let settings = self.settings
            let profile = role == .battery ? settings.batteryProfile : settings.controllerProfile
            let decoder: any DeviceProtocol = role == .battery
                ? BatteryDecoder(profile: profile, matchCode: settings.batteryMatchCode, channel: settings.batteryChannel, deviceName: p.name ?? "")
                : MotorDecoder(profile: profile, password: SecretStore.load("\(profile).password"))
            let session = Session(role: role, profile: profile, peripheral: p, decoder: decoder)
            sessions[role] = session; p.delegate = self; session.connectedAt = .now
            session.telemetryWatchdog.start(at: ProcessInfo.processInfo.systemUptime)
            p.discoverServices(nil)
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard let role = scanRole else { return }
        let name = p.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "未命名设备"
        let filter = role == .battery ? settings.batteryNameFilter : settings.controllerNameFilter
        if !filter.isEmpty && !name.localizedCaseInsensitiveContains(filter) { return }
        var profile = role == .battery ? settings.batteryProfile : settings.controllerProfile
        if profile.isEmpty, let guessed = role.profiles.keys.first(where: { name.lowercased().hasPrefix($0) }) { profile = guessed }
        let device = NearbyPeripheral(peripheral: p, name: name, rssi: rssi.intValue, suggestion: role.suggest(name) ?? profile)
        var list = nearby[role, default: []]
        if let i = list.firstIndex(where: { $0.id == device.id }) { list[i] = device } else { list.append(device) }
        nearby[role] = list.sorted { $0.rssi > $1.rssi }
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard let s = sessions.values.first(where: { $0.peripheral === p }) else { return }
        notices[s.role] = "已连接，正在发现服务"; s.connectedAt = .now
        s.telemetryWatchdog.start(at: ProcessInfo.processInfo.systemUptime)
        p.discoverServices(nil)
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard let s = sessions.values.first(where: { $0.peripheral === p }) else { return }
        s.startupTimer?.cancel(); s.flowTimer?.cancel(); s.pollTimer?.cancel(); s.watchdog?.cancel()
        notices[s.role] = "连接失败。\(error?.localizedDescription ?? "请重试")"; hub.clear(s.role); sessions.removeValue(forKey: s.role)
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard let s = sessions.values.first(where: { $0.peripheral === p }) else { return }
        s.startupTimer?.cancel(); s.pollTimer?.cancel(); s.flowTimer?.cancel(); s.watchdog?.cancel()
        connected.removeValue(forKey: s.role); hub.clear(s.role)
        notices[s.role] = error.map { "连接断开。\($0.localizedDescription)" } ?? "连接断开"
        sessions.removeValue(forKey: s.role)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = session(p), error == nil else { fail(session(p), "发现蓝牙服务失败"); return }
        guard let services = p.services, !services.isEmpty else { fail(s, "设备没有可用的蓝牙服务"); return }
        s.expectedCharacteristicServices = services.count
        s.completedCharacteristicServices = 0
        for service in services { p.discoverCharacteristics(nil, for: service) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let s = session(p), error == nil else { fail(session(p), "读取蓝牙特征失败"); return }
        guard let chars = service.characteristics else { return }
        for c in chars {
            let read = c.properties.contains(.notify) || c.properties.contains(.indicate)
            let write = c.properties.contains(.write)
            let fast = c.properties.contains(.writeWithoutResponse)
            s.endpoints.append(.init(service.uuid.uuidString, c.uuid.uuidString, notify: read, write: write, fast: fast))
        }
        s.completedCharacteristicServices += 1
        guard !s.channelSelectionStarted,
              s.completedCharacteristicServices == s.expectedCharacteristicServices else { return }
        s.channelSelectionStarted = true
        guard let channel = Channel.select(s.endpoints, profile: s.profile, antChannel: settings.batteryChannel) else {
            fail(s, "找不到可读写的设备蓝牙特征。确认协议型号后重试。"); return
        }
        s.channel = channel
        if let d = s.decoder as? BatteryDecoder {
            d.configureGatt(service: s.endpoints[channel.output].service,
                            notify: channel.inputs.map { s.endpoints[$0].uuid },
                            write: s.endpoints[channel.output].uuid)
        }
        s.notified = []
        for index in channel.inputs {
            guard let characteristic = p.characteristic(index, of: s.endpoints) else {
                fail(s, "找不到设备遥测特征")
                return
            }
            p.setNotifyValue(true, for: characteristic)
        }
        notices[s.role] = "正在订阅遥测"
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard let s = session(p), let channel = s.channel else { return }
        if error != nil { fail(s, "无法订阅蓝牙遥测通知"); return }
        s.notified.insert(notificationKey(for: c))
        let expectedNotifications = Set(channel.inputs.map { notificationKey(for: s.endpoints[$0]) })
        guard expectedNotifications.isSubset(of: s.notified) else { return }
        if let bootstrap = channel.bootstrap, let characteristic = p.characteristic(bootstrap, of: s.endpoints) {
            let command: [UInt8]
            if s.role == .motor, s.profile == "zhike" {
                command = s.decoder.initialCommands().first ?? []
            } else if s.role == .battery, s.profile == "huajiyuan",
                      channel.inputs.contains(where: { s.endpoints[$0].uuid == "ff03" }) {
                command = Array(repeating: 0xff, count: 17)
            } else { command = [] }
            if !command.isEmpty {
                let type: CBCharacteristicWriteType = channel.withoutResponse ? .withoutResponse : .withResponse
                p.writeValue(Data(command), for: characteristic, type: type)
            }
        }
        connected[s.role] = p.name ?? "车辆设备"; notices[s.role] = s.decoder.notice ?? "已连接，等待车辆数据"
        s.telemetryWatchdog.start(at: ProcessInfo.processInfo.systemUptime)
        s.watchdog?.cancel()
        startSetup(s)
        s.watchdog = Task { [weak self, weak s] in
            while let s, let self, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, self.sessions[s.role] === s else { return }
                let timedOut = s.telemetryWatchdog.timedOut(at: ProcessInfo.processInfo.systemUptime)
                if timedOut {
                    s.hasTelemetry = false
                    self.hub.clear(s.role)
                    if s.profile == "jiazhou" {
                        self.recover(s, reason: "甲胄数据中断，正在重新握手")
                    } else {
                        self.notices[s.role] = "蓝牙已连接，遥测数据已过期。请检查设备或重新连接。"
                    }
                } else if s.hasTelemetry { self.notices[s.role] = s.decoder.notice ?? "实时数据正常" }
            }
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let s = session(p), error == nil, let data = c.value else { return }
        for sample in s.decoder.ingest(Array(data)) {
            s.hasTelemetry = true
            s.telemetryWatchdog.received(at: ProcessInfo.processInfo.systemUptime)
            for (key, value) in sample.values where value.isFinite {
                let previous = s.peakValues[key] ?? value
                s.peakValues[key] = abs(value) > abs(previous) ? value : previous
            }
            notices[s.role] = s.decoder.notice ?? "实时数据正常"
            hub.update(DeviceSample(role: s.role, peripheralID: p.identifier,
                                    name: p.name ?? "车辆设备", reading: sample))
        }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard let s = session(p) else { return }
        if let error { notices[s.role] = "写入请求失败。\(error.localizedDescription)" }
        drain(s)
    }
    private func writeSetup(_ s: Session) {
        var commands = s.decoder.initialCommands()
        if s.role == .motor, s.profile == "zhike", s.channel?.bootstrap != nil, !commands.isEmpty {
            commands.removeFirst()
        }
        if !commands.isEmpty { s.queued = commands; drain(s) }
        else { schedulePoll(s) }
    }
    private func startSetup(_ s: Session) {
        s.startupTimer?.cancel()
        let epoch = s.epoch
        s.startupTimer = Task { [weak self, weak s] in
            guard let s, let self else { return }
            try? await Task.sleep(for: .seconds(max(0, (s.decoder as? MotorDecoder)?.startDelay ?? 0.1)))
            guard !Task.isCancelled, self.sessions[s.role] === s, s.epoch == epoch else { return }
            self.writeSetup(s)
        }
    }
    private func recover(_ s: Session, reason: String) {
        s.epoch = UUID()
        s.startupTimer?.cancel(); s.flowTimer?.cancel(); s.pollTimer?.cancel()
        s.queued.removeAll()
        s.decoder.reset()
        notices[s.role] = reason
        startSetup(s)
    }
    private func schedulePoll(_ s: Session) {
        guard s.pollTimer == nil || s.pollTimer?.isCancelled == true else { return }
        let epoch = s.epoch
        s.pollTimer = Task { [weak self, weak s] in
            guard let s, let self else { return }
            while !Task.isCancelled, self.sessions[s.role] === s {
                try? await Task.sleep(for: .milliseconds(Int(s.decoder.pollInterval * 1000)))
                guard !Task.isCancelled, self.sessions[s.role] === s, s.epoch == epoch else { return }
                let frames = s.decoder.poll()
                for frame in frames { self.transmit(frame, session:s) }
            }
            if self.sessions[s.role] === s, s.epoch == epoch { s.pollTimer = nil }
        }
    }
    private func transmit(_ bytes: [UInt8], session s: Session) {
        guard let ch=s.channel.flatMap({ s.peripheral.characteristic($0.output, of:s.endpoints) }), s.peripheral.state == .connected else { return }
        let mode: CBCharacteristicWriteType = s.channel!.withoutResponse ? .withoutResponse : .withResponse
        if mode == .withResponse && s.peripheral.canSendWriteWithoutResponse == false && ch.properties.contains(.writeWithoutResponse) && !ch.properties.contains(.write) { notices[s.role]="蓝牙发送暂不可用"; return }
        s.peripheral.writeValue(Data(bytes), for:ch, type:mode)
    }
    private func drain(_ s: Session) {
        guard !s.queued.isEmpty else { schedulePoll(s); return }
        let data=s.queued.removeFirst(); transmit(data,session:s)
        let epoch = s.epoch
        if s.channel?.withoutResponse == true { s.flowTimer=Task { [weak self,weak s] in
            try? await Task.sleep(for:.milliseconds(140))
            guard !Task.isCancelled, let self, let s, self.sessions[s.role] === s, s.epoch == epoch else { return }
            self.drain(s)
        }}
    }
    private func fail(_ s: Session?, _ message: String) {
        guard let s else { return }
        notices[s.role]=message; hub.clear(s.role)
        s.startupTimer?.cancel(); s.flowTimer?.cancel(); s.pollTimer?.cancel(); s.watchdog?.cancel()
        central.cancelPeripheralConnection(s.peripheral)
    }
    private func session(_ p: CBPeripheral) -> Session? { sessions.values.first { $0.peripheral === p } }
}

private extension CBPeripheral {
    func characteristic(_ index: Int, of endpoints: [Channel.Endpoint]) -> CBCharacteristic? {
        let endpoint=endpoints[index]
        return services?.first(where: {$0.uuid.uuidString.lowercased()==endpoint.service})?.characteristics?.first(where: {$0.uuid.uuidString.lowercased()==endpoint.uuid})
    }
}

private extension BluetoothService {
    func notificationKey(for endpoint: Channel.Endpoint) -> String {
        "\(endpoint.service)|\(endpoint.uuid)"
    }

    func notificationKey(for characteristic: CBCharacteristic) -> String {
        "\(characteristic.service?.uuid.uuidString.lowercased() ?? "")|\(characteristic.uuid.uuidString.lowercased())"
    }
}
