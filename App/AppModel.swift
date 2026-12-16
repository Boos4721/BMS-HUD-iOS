import Foundation
import SwiftUI
import BMSCore

@MainActor @Observable final class AppModel {
    let state = HUDState()
    let settingsStore = SettingsStore()
    let hub = TelemetryHub()
    let bluetooth: BluetoothService
    let location = LocationService()
    let historyStore: HistoryStore
    var route: String?
    var demo = false
    var rideRecorder = RideRecorder()
    var speedRecorder = SpeedSession()
    var clock = Date.now
    private var timer: Task<Void, Never>?
    private var saveTimer: Task<Void, Never>?
    private var archive = HistoryArchive()
    private var previousRideStartTime: Int64?
    private var lastRideSaveAt: Int64 = 0

    init() throws {
        historyStore = try HistoryStore()
        archive = historyStore.load()
        bluetooth = BluetoothService(hub: hub)
        state.history = archive
        state.settings = settingsStore.value
        bluetooth.configure(state.settings)
        hub.changed = { [weak self] role in
            guard let self else { return }
            if role == .battery { self.state.battery = self.hub.battery }
            else { self.state.controller = self.hub.controller }
            self.refresh()
        }
        location.start()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }
    func settingsChanged() {
        state.settings = settingsStore.value
        bluetooth.configure(state.settings)
        location.start()
    }
    func scan(_ role: Role) {
        if demo { endDemo() }
        bluetooth.scan(role)
    }
    func deviceAction(_ role: Role) {
        if demo { endDemo() }
        else if bluetooth.scanRole == role { bluetooth.stopScan(role) }
        else if bluetooth.id(role) != nil { bluetooth.disconnect(role) }
        else { scan(role) }
    }
    func deviceActionTitle(_ role: Role) -> String {
        if demo { return "退出演示" }
        if bluetooth.scanRole == role { return "停止扫描" }
        if bluetooth.connected[role] != nil { return "断开" }
        return bluetooth.id(role) == nil ? "连接" : "取消连接"
    }
    func connect(_ item: NearbyPeripheral, role: Role) {
        if demo { endDemo() }
        if item.suggestion != nil {
            if role == .motor { state.settings.controllerProfile = item.suggestion! }
            else { state.settings.batteryProfile = item.suggestion! }
            settingsStore.value = state.settings
            bluetooth.configure(state.settings)
        }
        bluetooth.connect(item, role: role)
    }
    func toggleRide() {
        if demo { endDemo() }
        let now = stamp
        if rideRecorder.isRiding {
            if let record = rideRecorder.stop(at: now) { finish(record) }
            location.stopRecording()
        } else {
            rideRecorder.start(at: now)
            location.startRecording()
        }
        refresh()
    }
    func toggleSpeed() {
        if demo { endDemo() }
        let now = stamp
        if speedRecorder.running {
            if let record = speedRecorder.stop(name: state.settings.vehicleName, at: now) {
                archive.speeds.insert(record, at: 0); archive.speeds = Array(archive.speeds.prefix(100)); saveHistory()
            }
        } else { speedRecorder.start(at: now) }
        refresh()
    }
    func setTheme(_ theme: String) { state.settings.theme = theme; settingsStore.value = state.settings; settingsChanged() }
    func export(_ category: BackupCategory) throws -> Data { try archive.export(category: category) }
    func exportDiagnostics() throws -> Data {
        let channels = Role.allCases.map { role in
            ConnectionDiagnostics.Channel(role: role,
                profile: role == .battery ? state.settings.batteryProfile : state.settings.controllerProfile,
                connected: demo || bluetooth.connected[role] != nil,
                status: demo ? .live : bluetooth.telemetryStatus(role),
                reading: role == .battery ? (demo ? state.battery : hub.battery) : (demo ? state.controller : hub.controller),
                peakValues: demo ? [:] : bluetooth.peakValues(role))
        }
        return try ConnectionDiagnostics(demo: demo, channels: channels).export()
    }
    func importBackup(_ data: Data, category: BackupCategory = .all) throws {
        if demo { endDemo() }
        _ = try archive.merge(data, category: category); state.history = archive; saveHistory()
    }
    func clearHistory() { archive = HistoryArchive(); state.history = archive; saveHistory() }
    func archiveRides(_ rides:[RideRecord]) {
        if demo { state.history.rides = rides; return }
        archive.rides=rides;saveHistory()
    }
    var canStartDemo: Bool {
        bluetooth.scanRole == nil && Role.allCases.allSatisfy { bluetooth.id($0) == nil }
            && !rideRecorder.isRiding && !speedRecorder.running
    }
    func endDemo() {
        demo = false
        state.history = archive
        state.battery = hub.battery
        state.controller = hub.controller
        refresh()
    }
    func addDemoSample() {
        guard canStartDemo else { return }
        demo = true
        state.history = DemoData.history()
        state.batteryOnline = true; state.controllerOnline = true
        state.battery = Reading(values:["voltageV":72.4,"currentA":8.2,"powerW":594.0,"soc":76,"capacityAh":45,"remainingAh":34.2,"deltaV":0.016,"temperatureC":31.4,"seriesCount":20], cells:(0..<20).map{3.60+Double(($0*7)%20)/1000}, temperatures:[30.8,31.4], raw:["sample":1])
        state.controller = Reading(values:["busVoltageV":72.2,"busCurrentA":8.5,"powerW":613,"motorRpm":1320,"phaseCurrentSingleA":25,"motorTemperatureC":48,"mosTemperatureC":51], text:["gearText":"SPORT","directionText":"前进","runtimeStateText":"运行","model":"DS11_1"],raw:["busVoltageV":72,"busCurrentA":8,"phaseCurrentSingleA":25])
        refresh()
    }
    func refresh() {
        let s=state.settings
        let battery=state.battery
        let controller=state.controller
        state.batteryOnline = bluetooth.connected[.battery] != nil || demo
        state.controllerOnline = bluetooth.connected[.motor] != nil || demo
        state.locationSpeedKmh = demo ? 38.6 : location.speedKmh
        let trustedMotor = state.controllerOnline && controller?.uncalibrated == false ? controller : nil
        let meter = trustedMotor?.values["controllerSpeedKmh"] ?? VehicleSpeed.controller(
            rpm: trustedMotor?.values["motorRpm"], circumferenceMm: s.tireCircumferenceMM,
            reductionRatio: s.reductionRatio, polePairs: s.polePairs)
        state.locationSpeedKmh = VehicleSpeed.resolve(source:s.speedSource, gps:state.locationSpeedKmh,
                                                     controller:meter, correctionPercent:s.speedCorrectionPercent)
        if var battery, state.batteryOnline, !battery.uncalibrated {
            var merged=battery
            if merged.values["powerW"] == nil, let v=merged.values["voltageV"], let a=merged.values["currentA"] {
                merged.values["powerW"] = v*a
            }
            battery=merged
            state.battery=merged
        }
        let trustedBattery = battery.flatMap { $0.uncalibrated ? nil : $0 }
        if let voltage=trustedBattery?.values["voltageV"], let current=trustedBattery?.values["currentA"],
           let speed=state.speedKmh {
            let whPerKm=abs(voltage*current)/max(speed,3.0)
            if whPerKm.isFinite, whPerKm>0 { state.rangeKm = trustedBattery?.values["remainingAh"].map{$0*voltage/(whPerKm+0.01)} }
            else { state.rangeKm=nil }
        } else { state.rangeKm=nil }
    }
    private var stamp: Int64 { Int64(Date.now.timeIntervalSince1970*1_000) }
    private func tick() {
        clock = .now
        refresh()
        if demo {
            let seconds=Double(Int(clock.timeIntervalSince1970)%40)
            state.locationSpeedKmh = 32 + 9*sin(seconds/6)
            if var sample=state.controller { sample.values["motorRpm"] = 1_100+260*cos(seconds/7); state.controller=sample }
            if var sample=state.battery {
                let current = 7 + 3 * sin(seconds / 5)
                sample.values["currentA"] = current
                sample.values["powerW"] = sample.values["voltageV"].map { $0 * current }
                state.battery = sample
            }
            return
        }
        let trustedBattery = state.batteryOnline
            ? state.battery.flatMap { $0.uncalibrated ? nil : $0 }
            : nil
        let voltage = trustedBattery?.values["voltageV"]
        let current = trustedBattery?.values["currentA"]
        let wasRiding = rideRecorder.isRiding
        if let done=rideRecorder.update(RideInput(timestamp:stamp,
            online:state.batteryOnline || state.controllerOnline,
            speedKmh:state.speedKmh ?? 0,gpsSpeedKmh:location.speedKmh,
            accelerationStdDev:location.accelerationStdDev,voltageV:voltage,currentA:current,
            point:location.lastPoint,autoStart:state.settings.autoStartRide)) { finish(done) }
        if !wasRiding && rideRecorder.isRiding { location.startRecording() }
        if wasRiding && !rideRecorder.isRiding { location.stopRecording() }
        if speedRecorder.running {
            let power = voltage.flatMap { v in current.map { v * $0 } }
            speedRecorder.update(timestamp:stamp,speedKmh:state.speedKmh ?? 0,
                powerW:power,accuracyM:location.accuracyM)
        }
        state.ride=rideRecorder.current
        saveCurrentRideIfNeeded()
    }
    private func finish(_ record: RideRecord) {
        upsertRide(record)
        state.ride=nil;saveHistory()
    }
    private func saveCurrentRideIfNeeded() {
        guard rideRecorder.isRiding, let ride=rideRecorder.current else { return }
        guard ride.startTime != previousRideStartTime || stamp - lastRideSaveAt >= 10_000 else { return }
        upsertRide(ride)
        state.history = archive
        historyStore.save(archive)
        previousRideStartTime=ride.startTime
        lastRideSaveAt=stamp
    }
    private func upsertRide(_ record: RideRecord) {
        archive.saveRide(record)
    }
    private func saveHistory() {
        state.history=archive
        historyStore.save(archive)
        previousRideStartTime=nil
        lastRideSaveAt=0
    }
}
