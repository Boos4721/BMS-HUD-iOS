import SwiftUI
import Charts
import MapKit
import UniformTypeIdentifiers
import CoreLocation
import UIKit
import BMSCore

private enum Page: String, CaseIterable, Identifiable {
    case dashboard="看板", controller="控制器", battery="电池", rides="骑行", speed="测速", settings="设置"
    var id: Self { self }
    var icon: String {
        switch self {
        case .dashboard: "speedometer"
        case .controller: "bolt.car"
        case .battery: "battery.100percent"
        case .rides: "map"
        case .speed: "gauge.with.dots.needle.67percent"
        case .settings: "gearshape"
        }
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct HUDRoot: View {
    @Bindable var model: AppModel
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene
    @State private var page: Page = .dashboard
    @State private var fileExport = false
    @State private var fileImport = false
    @State private var exportData = Data()
    @State private var error = ""
    private var classic: Bool { isClassicBuild }

    var body: some View {
        Group {
            if width == .regular && !classic {
                NavigationSplitView {
                    List {
                        ForEach(Page.allCases) { item in
                            Button { page = item } label: {
                                Label(item.rawValue, systemImage: item.icon)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(page == item ? Color.accentColor.opacity(0.12) : nil)
                        }
                    }
                    .navigationTitle("BMS-HUD")
                    .listStyle(.sidebar)
                    .navigationSplitViewColumnWidth(min:190,ideal:230,max:290)
                } detail: {
                    NavigationStack {
                        ZStack { Color(uiColor:.systemGroupedBackground).ignoresSafeArea(); content(page) }
                            .navigationTitle(page.rawValue)
                            .toolbarTitleDisplayMode(.inline)
                            .toolbar { connectionToolbar }
                    }
                }
            } else {
                NavigationStack {
                    ZStack {
                        (classic ? Color(red:0.055,green:0.065,blue:0.06) : Color(uiColor:.systemGroupedBackground)).ignoresSafeArea()
                        content(page)
                    }
                    .navigationTitle(page.rawValue)
                    .toolbarTitleDisplayMode(.inline)
                    .toolbar { connectionToolbar }
                    .safeAreaInset(edge:.bottom,spacing:0) { pageBar }
                }
            }
        }
        .preferredColorScheme(selectedColorScheme)
        .tint(classic ? Color(red:1,green:0.82,blue:0.12) : .accentColor)
        .onAppear { updateIdleTimer(for: scene) }
        .onChange(of:model.state.settings) { _, _ in
            model.settingsChanged()
            updateIdleTimer(for: scene)
        }
        .onChange(of:scene) { _, phase in
            updateIdleTimer(for: phase)
            if phase == .active { model.settingsChanged() }
        }
        .fileExporter(isPresented:$fileExport,document:BackupDocument(data:exportData),contentType:.json,
                      defaultFilename:"bms-hud-history") { result in
            if case .failure(let failure)=result { error=failure.localizedDescription }
        }
        .fileImporter(isPresented:$fileImport,allowedContentTypes:[.json]) { result in
            do {
                let url=try result.get()
                let scoped=url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try model.importBackup(Data(contentsOf:url))
            } catch { self.error=error.localizedDescription }
        }
        .alert("操作失败",isPresented:Binding(get:{!error.isEmpty},set:{if !$0 {error=""}})) {
            Button("好",role:.cancel) { error="" }
        } message: { Text(error) }
    }
    private var selectedColorScheme: ColorScheme? {
        if classic { return .dark }
        switch model.state.settings.theme {
        case "light", "ios": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    private func updateIdleTimer(for phase: ScenePhase) {
        UIApplication.shared.isIdleTimerDisabled = model.state.settings.keepAwake && phase == .active
    }
    private var connectionToolbar: some ToolbarContent {
        ToolbarItem(placement:.topBarTrailing) {
            HStack(spacing:8) {
                connectionDot(model.state.batteryOnline || model.state.controllerOnline, demo:model.demo)
                Menu {
                    Button("连接电池",systemImage:"battery.100percent") { startScan(.battery) }
                    Button("连接控制器",systemImage:"bolt.car") { startScan(.motor) }
                    Button(model.demo ? "退出演示" : "演示数据",systemImage:model.demo ? "stop.circle" : "play.rectangle") {
                        if model.demo { model.endDemo() } else { model.addDemoSample() }
                    }
                } label: { Image(systemName:"plus.circle").font(.title3) }
            }
        }
    }
    private var pageBar: some View {
        HStack(spacing:2) {
            ForEach(Page.allCases) { item in
                Button { page=item } label: {
                    VStack(spacing:4) {
                        Image(systemName:item.icon).font(.system(size:18,weight:page == item ? .semibold : .regular))
                        Text(item.rawValue).font(.system(size:10,weight:page == item ? .semibold : .regular)).lineLimit(1)
                    }
                    .foregroundStyle(page == item ? (classic ? Color(red:1,green:0.82,blue:0.12) : Color.accentColor) : .secondary)
                    .frame(maxWidth:.infinity).frame(height:54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
            }
        }
        .padding(.horizontal,3)
        .frame(maxWidth:780)
        .background(classic ? Color(red:0.08,green:0.09,blue:0.085) : Color(uiColor:.systemBackground))
        .frame(maxWidth:.infinity)
        .overlay(alignment:.top) { Rectangle().fill(classic ? Color.white.opacity(0.1) : Color.primary.opacity(0.12)).frame(height:0.5) }
    }
    @ViewBuilder private func content(_ destination: Page) -> some View {
        Group {
            switch destination {
            case .dashboard: DashboardPage(model:model,classic:classic,onScan:{startScan($0)})
            case .controller: ControllerPage(model:model,classic:classic)
            case .battery: BatteryPage(model:model,classic:classic)
            case .rides: RidePage(model:model)
            case .speed: SpeedPage(model:model)
            case .settings: SettingsPage(model:model,scan:{startScan($0)},export:{category in
                do { exportData=try model.export(category);fileExport=true } catch { self.error=error.localizedDescription }
            },importFile:{fileImport=true},exportDiagnostics:{
                do { exportData=try model.exportDiagnostics();fileExport=true } catch { self.error=error.localizedDescription }
            })
            }
        }
        .id(destination)
    }
    private func connectionDot(_ online:Bool, demo:Bool)->some View {
        Circle().fill(online ? .green : .gray.opacity(0.5)).frame(width:8,height:8).accessibilityLabel(demo ? "演示数据" : online ? "已连接" : "未连接")
    }
    private func startScan(_ role:Role) {
        page = role == .battery ? .battery : .controller
        model.scan(role)
    }
}

private struct DashboardPage: View {
    @Bindable var model: AppModel
    var classic: Bool
    var onScan:(Role)->Void
    private let columns=[GridItem(.flexible(),spacing:12),GridItem(.flexible(),spacing:12)]
    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                status
                speedCard
                LazyVGrid(columns:columns,spacing:12) {
                    ForEach(model.state.settings.dashboardKeys,id:\.self) { key in metric(key) }
                }
                if let alarms=model.state.battery?.text["alarms"], !alarms.isEmpty { alarm(alarms) }
                if let note=model.state.controller?.uncalibrated, note { calibration }
                quickActions
            }
            .padding(16)
            .frame(maxWidth:780)
            .frame(maxWidth:.infinity)
        }
        .background(classic ? Color(red:0.07,green:0.08,blue:0.075) : Color.clear)
    }
    private var status:some View {
        HStack(spacing:10) {
            Label(model.demo ? "电池演示" : model.state.batteryOnline ? "电池已连接":"电池未连接",systemImage:"battery.100percent")
                .foregroundStyle(model.state.batteryOnline ? .green:.secondary)
            Spacer(minLength:4)
            Label(model.demo ? "控制器演示" : model.state.controllerOnline ? "控制器已连接":"控制器未连接",systemImage:"bolt.car")
                .foregroundStyle(model.state.controllerOnline ? .green:.secondary)
        }
        .font(.caption.weight(.medium)).padding(.horizontal,4).padding(.vertical,5)
    }
    private var speedCard:some View {
        VStack(spacing:2) {
            HStack { Text(model.state.settings.vehicleName).font(.subheadline.weight(.medium));Spacer();Text(model.state.controller?.text["gearText"] ?? "").font(.subheadline.weight(.bold)).foregroundStyle(.orange) }
            ZStack {
                Semicircle(ratio:ratio).stroke(AngularGradient(colors:[.mint,.cyan,.blue],center:.center,startAngle:.degrees(180),endAngle:.degrees(360)),style:StrokeStyle(lineWidth:14,lineCap:.round)).frame(height:166).padding(.horizontal,24).padding(.top,12)
                VStack(spacing:0) {
                    Spacer().frame(height:77)
                    Text(model.state.speedKmh.map{String(format:"%.0f",$0)} ?? "--")
                        .font(.system(size:76,weight:.light,design:.rounded).monospacedDigit()).contentTransition(.numericText())
                    Text("km/h").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing:14) {
                        Label(model.state.controller?.text["directionText"] ?? "停止",systemImage:"arrow.up")
                        if let range=model.state.rangeKm { Label("约 \(range.formatted(.number.precision(.fractionLength(0)))) km",systemImage:"arrow.trianglehead.2.clockwise.rotate.90") }
                    }.font(.caption).foregroundStyle(.secondary).padding(.top,8)
                }
            }
            .frame(height:210)
            Text("\(model.state.display("powerW")) W")
                .font(.headline.monospacedDigit()).foregroundStyle(.orange)
        }
        .hudCard(classic:classic)
        .animation(.snappy(duration:0.35),value:model.state.speedKmh)
    }
    private var ratio: Double {
        let value=model.state.settings.gaugeMode == "speed" ? model.state.speedKmh ?? 0 : max(0,model.state.battery?.values["powerW"] ?? 0)
        let limit=model.state.settings.gaugeMode == "speed" ? model.state.settings.speedGaugeMaximum : model.state.settings.powerGaugeMaximum
        return min(1,max(0,value/max(1,limit)))
    }
    private func metric(_ key:String)->some View {
        let descriptor=DashboardMetric.labels.first{$0.0==key}
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(descriptor?.1 ?? key).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer(minLength:0)
                Image(systemName:metricIcon(key)).font(.caption).foregroundStyle(.secondary.opacity(0.8))
            }
            HStack(alignment:.firstTextBaseline,spacing:4) {
                Text(model.state.display(key)).font(.system(size:27,weight:.medium,design:.rounded).monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
                Text(descriptor?.2 ?? "").font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:classic)
    }
    private var calibration:some View {
        Label("甲胄读数未完成实车标定，界面同时保留原始值。相关数值仅供核对，不用于续航计算。",systemImage:"exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:classic)
    }
    private func alarm(_ text:String)->some View {
        Label(text,systemImage:"exclamationmark.octagon.fill").font(.caption).foregroundStyle(.red)
            .frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:classic)
    }
    private var quickActions:some View {
        HStack(spacing:10) {
            Button { onScan(.battery) } label:{Label("扫描电池",systemImage:"battery.100percent").frame(maxWidth:.infinity)}.buttonStyle(.bordered)
            Button { onScan(.motor) } label:{Label("扫描控制器",systemImage:"bolt.car").frame(maxWidth:.infinity)}.buttonStyle(.bordered)
        }.controlSize(.regular).padding(.top,4)
    }
}

private struct ControllerPage:View {
    @Bindable var model:AppModel
    var classic:Bool
    private var reading:Reading? { model.state.controller }
    private let columns=[GridItem(.flexible(),spacing:10),GridItem(.flexible(),spacing:10)]
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text(localizedProfileName(role: .motor, profile: model.state.settings.controllerProfile)).font(.title2.bold())
                        Text(model.demo ? "演示数据" : model.bluetooth.connected[.motor] ?? model.bluetooth.notices[.motor] ?? "未连接").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.deviceAction(.motor) } label: {
                        Label(model.deviceActionTitle(.motor),systemImage:model.demo ? "play.slash" : model.state.controllerOnline ? "xmark.circle":"antenna.radiowaves.left.and.right")
                    }.buttonStyle(.borderedProminent)
                }
                VStack(alignment:.leading,spacing:9) {
                    Text("实时电气").font(.headline)
                    LazyVGrid(columns:columns,spacing:10) {
                        ForEach(Instrument.electrical(profile:model.state.settings.controllerProfile,reading:reading)) { item in
                            InstrumentMetricCard(instrument:item,reading:reading,classic:classic)
                        }
                    }
                }
                VStack(alignment:.leading,spacing:9) {
                    Text("相电流").font(.headline)
                    LazyVGrid(columns:columns,spacing:10) {
                        ForEach(Instrument.phaseItems(profile:model.state.settings.controllerProfile,reading:reading)) { item in
                            InstrumentMetricCard(instrument:item,reading:reading,classic:classic)
                        }
                    }
                }
                VStack(alignment:.leading,spacing:9) {
                    Text("运行状态").font(.headline)
                    if statusLabels.isEmpty {
                        Text("等待运行状态").font(.caption).foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:90),alignment:.leading)],alignment:.leading,spacing:8) {
                            ForEach(statusLabels,id:\.self) { label in
                                Text(label).font(.caption.bold()).padding(.horizontal,10).padding(.vertical,7).background(.thinMaterial,in:Capsule())
                            }
                        }
                    }
                }
                if let fault=reading?.text["faultText"],!fault.isEmpty {
                    Label(localizedHardwareText(fault),systemImage:"exclamationmark.triangle.fill")
                        .foregroundStyle(.red).font(.subheadline).hudCard(classic:classic)
                }
                if let code=reading?.text["rawFaultCode"],!code.isEmpty {
                    LabeledContent("故障码",value:code).font(.caption.monospaced()).hudCard(classic:classic)
                }
                if let raw=reading?.raw,!raw.isEmpty {
                    DisclosureGroup("原始读数") {
                        LazyVGrid(columns:columns,alignment:.leading,spacing:9) {
                            ForEach(raw.keys.sorted(),id:\.self) { key in
                                VStack(alignment:.leading,spacing:3) {
                                    Text(localizedRawLabel(key)).font(.caption).foregroundStyle(.secondary)
                                    Text("\(raw[key] ?? 0)").font(.caption.monospaced())
                                }.frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.padding(.top,10)
                    }.hudCard(classic:classic)
                }
                if reading?.uncalibrated == true {
                    Label("甲胄读数尚未实车标定。原始整数可在上方核对，电气仪表暂不显示单位读数。",systemImage:"exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:classic)
                }
                Label(model.demo ? "演示数据" : model.bluetooth.notices[.motor] ?? "等待控制器数据",systemImage:"antenna.radiowaves.left.and.right").font(.caption).foregroundStyle(.secondary)
                if !model.bluetooth.nearby[.motor,default:[]].isEmpty { DevicePicker(model:model,role:.motor,classic:classic) }
            }.padding(16).frame(maxWidth:760).frame(maxWidth:.infinity)
        }
    }
    private var statusLabels: [String] {
        ["gearText","speedModeText","directionText","runtimeStateText"].compactMap { key in
            guard let value=reading?.text[key],!value.isEmpty else { return nil }
            return localizedControllerStatus(value)
        }
    }
}

private struct BatteryPage:View {
    @Bindable var model:AppModel
    var classic:Bool
    private var reading:Reading?{model.state.battery}
    private var batteryItems:[Instrument] {
        let pinned:[Instrument]=[.voltageV,.currentA,.powerW,.soc]
        return pinned
            + Instrument.battery.filter { !pinned.contains($0) && $0.number(reading) != nil }
            + Instrument.extraBattery.filter { $0.number(reading) != nil }
    }
    private let columns=[GridItem(.flexible(),spacing:10),GridItem(.flexible(),spacing:10)]
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    VStack(alignment:.leading,spacing:4){Text(localizedProfileName(role: .battery, profile: model.state.settings.batteryProfile)).font(.title2.bold());Text(model.demo ? "演示数据" : model.bluetooth.connected[.battery] ?? model.bluetooth.notices[.battery] ?? "未连接").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    Button { model.deviceAction(.battery) } label:{Label(model.deviceActionTitle(.battery),systemImage:model.demo ? "play.slash" : model.state.batteryOnline ? "xmark.circle":"antenna.radiowaves.left.and.right")}.buttonStyle(.borderedProminent)
                }
                VStack(alignment:.leading,spacing:9) {
                    Text("电池数据").font(.headline)
                    LazyVGrid(columns:columns,spacing:10) {
                        ForEach(batteryItems) { item in
                            InstrumentMetricCard(instrument:item,reading:reading,classic:classic)
                        }
                    }
                }
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text("电芯电压").font(.headline)
                        Spacer()
                        if let cells=reading?.cells,!cells.isEmpty { Text("\(cells.count) 串").font(.caption).foregroundStyle(.secondary) }
                    }
                    if let cells=reading?.cells,!cells.isEmpty {
                        Chart(Array(cells.enumerated()),id:\.offset){index,value in
                            BarMark(x:.value("电芯",index+1),y:.value("电压",value)).foregroundStyle(cellColor(value,cells:cells)).cornerRadius(3)
                        }.chartYAxisLabel("V").frame(height:180).hudCard(classic:classic)
                    } else {
                        VStack(spacing:7) {
                            Image(systemName:"chart.bar.xaxis").font(.title2).foregroundStyle(.secondary)
                            Text("暂无电芯数据").font(.subheadline.weight(.medium))
                            Text("连接电池后显示单体电压").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,minHeight:112).hudCard(classic:classic)
                    }
                }
                if let alarms=reading?.text["alarms"],!alarms.isEmpty { Label(localizedHardwareText(alarms),systemImage:"exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).hudCard(classic:classic) }
                HStack(spacing:12){if reading?.values["chargeMosState"] != nil { Label(state("chargeMosState"),systemImage:"bolt.badge.clock") };if reading?.values["dischargeMosState"] != nil { Label(state("dischargeMosState"),systemImage:"bolt.car") }}.font(.caption)
                Label(model.demo ? "演示数据" : model.bluetooth.notices[.battery] ?? "等待电池数据",systemImage:"antenna.radiowaves.left.and.right").font(.caption).foregroundStyle(.secondary)
                if !model.bluetooth.nearby[.battery,default:[]].isEmpty { DevicePicker(model:model,role:.battery,classic:classic) }
            }.padding(16).frame(maxWidth:760).frame(maxWidth:.infinity)
        }
    }
    private func state(_ key:String)->String{reading?.values[key] == 1 ? (key == "chargeMosState" ? "充电功率管开启":"放电功率管开启"):(key == "chargeMosState" ? "充电功率管关闭":"放电功率管关闭")}
}

private struct RidePage:View {
    @Bindable var model:AppModel
    @State private var detail:RideRecord?
    private var livePoints:[TrackPoint]{model.location.points}
    private var completedRides:[RideRecord]{
        let activeStart=model.rideRecorder.current?.startTime
        return model.state.history.rides.filter{$0.startTime != activeStart}
    }
    var body:some View {
        ScrollView {
            VStack(spacing:13) {
                if let record=model.rideRecorder.current {
                    VStack(alignment:.leading,spacing:12){HStack{Label(model.rideRecorder.isManual ? "手动记录中":"骑行记录中",systemImage:"record.circle").foregroundStyle(.red);Spacer();Text(Date(timeIntervalSince1970:Double(record.startTime)/1000),style:.timer).font(.title3.monospacedDigit())}
                        HStack{summary("距离",String(format:"%.2f km",record.distanceKm));summary("最高速度",String(format:"%.0f km/h",record.maxSpeedKmh));summary("能耗",record.consumedWh.map{String(format:"%.0f Wh",$0)} ?? "--")}
                        Button(role:.destructive){model.toggleRide()}label:{Label("结束骑行",systemImage:"stop.fill").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent)
                    }.hudCard(classic:false)
                } else {
                    VStack(spacing:12){Image(systemName:"bicycle").font(.system(size:35)).foregroundStyle(.cyan);Text("就绪，等待骑行").font(.headline)
                        Text(model.state.controllerOnline && !model.state.batteryOnline ? "已连接甲胄控制器，可以单独记录轨迹和速度。电池能耗数据会显示为 --。":"开启手动记录，或在设置中启用自动识别。")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button{model.toggleRide()}label:{Label("开始手动骑行",systemImage:"record.circle").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent)
                    }.frame(maxWidth:.infinity).hudCard(classic:false)
                }
                if livePoints.count>1 { TrackMap(points:livePoints,interactive:true).frame(height:235).clipShape(RoundedRectangle(cornerRadius:17)).overlay(RoundedRectangle(cornerRadius:17).stroke(.quaternary)) }
                HStack{Text("骑行历史").font(.headline);Spacer();Text("\(completedRides.count) 次").font(.caption).foregroundStyle(.secondary)}
                if completedRides.isEmpty { ContentUnavailableView("还没有骑行记录",systemImage:"map",description:Text("连接控制器后开始骑行，或手动启动一段记录。")) }
                else { ForEach(completedRides){record in Button{detail=record}label:{RideRow(record:record)}.buttonStyle(.plain).swipeActions{Button(role:.destructive){delete(record)}label:{Label("删除",systemImage:"trash")}}} }
            }.padding(16).frame(maxWidth:780).frame(maxWidth:.infinity)
        }
        .sheet(item:$detail){RideDetail(record:$0)}
    }
    private func summary(_ title:String,_ value:String)->some View{VStack(spacing:3){Text(value).font(.title3.monospacedDigit().weight(.semibold));Text(title).font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity)}
    private func delete(_ record:RideRecord){var rows=model.state.history.rides;rows.removeAll{$0.id==record.id};model.archiveRides(rows)}
}

private struct SpeedPage:View {
    @Bindable var model:AppModel
    var body:some View {
        ScrollView { VStack(spacing:14) {
            VStack(spacing:8){Image(systemName:"speedometer").font(.largeTitle).foregroundStyle(.cyan);Text(model.state.speedKmh.map{String(format:"%.1f",$0)} ?? "--").font(.system(size:82,weight:.light,design:.rounded).monospacedDigit()).contentTransition(.numericText());Text("km/h").foregroundStyle(.secondary)
                HStack{Label(model.state.settings.speedSource == "controller" ? "控制器测速":"GPS 测速",systemImage:"location.fill");if let accuracy=model.location.accuracyM{Label("±\(accuracy.formatted(.number.precision(.fractionLength(0)))) m",systemImage:"scope")}}.font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).hudCard(classic:false)
            Button{model.toggleSpeed()}label:{Label(model.speedRecorder.running ? "结束本次测速":"开始测速",systemImage:model.speedRecorder.running ? "stop.fill":"play.fill").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).tint(model.speedRecorder.running ? .red:.blue)
            HStack{Text("测速历史").font(.headline);Spacer();Text("\(model.state.history.speeds.count) 条").font(.caption).foregroundStyle(.secondary)}
            ForEach(model.state.history.speeds){record in HStack{VStack(alignment:.leading){Text(Date(timeIntervalSince1970:Double(record.startTime)/1000),format:.dateTime.month(.abbreviated).day().hour().minute()).font(.subheadline.weight(.medium));Text(String(format:"%.2f km · %.1f km/h 平均",record.distanceKm,record.averageSpeedKmh)).font(.caption).foregroundStyle(.secondary)};Spacer();Text(String(format:"%.0f",record.maxSpeedKmh)).font(.title2.monospacedDigit().bold());Text("km/h").font(.caption).foregroundStyle(.secondary)}.hudCard(classic:false)}
        }.padding(16).frame(maxWidth:700).frame(maxWidth:.infinity) }
    }
}

private struct SettingsPage:View {
    @Bindable var model:AppModel
    var scan:(Role)->Void
    var export:(BackupCategory)->Void
    var importFile:()->Void
    var exportDiagnostics:()->Void
    @State private var password=""
    @State private var showDiagnostics=false
    var body:some View {
        Form {
            Section("设备连接") {
                roleSection(.battery)
                roleSection(.motor)
                LabeledContent("电池蓝牙过滤词"){TextField("留空显示全部设备",text:binding(\.batteryNameFilter)).multilineTextAlignment(.trailing)}
                LabeledContent("控制器过滤词"){TextField("留空显示全部设备",text:binding(\.controllerNameFilter)).multilineTextAlignment(.trailing)}
                LabeledContent("蓝石口令 / LANBAO 配对码") { TextField("仅适用于你的设备",text:binding(\.batteryMatchCode)).textInputAutocapitalization(.never).autocorrectionDisabled() }
                SecureField("控制器连接密码（如需要）",text:$password)
                    .onChange(of:password){_,value in SecretStore.save(value,key:"\(model.state.settings.controllerProfile).password")}
                Button("扫描电池"){scan(.battery)}
                Button("扫描控制器"){scan(.motor)}
            }
            Section("仪表设置") {
                LabeledContent("车辆名称"){TextField("车辆",text:binding(\.vehicleName)).multilineTextAlignment(.trailing)}
                Picker("主题",selection:binding(\.theme)){Text("跟随系统").tag("system");Text("浅色").tag("light");Text("深色").tag("dark")}
                Picker("功率表类型",selection:binding(\.gaugeMode)){Text("功率").tag("power");Text("速度").tag("speed")}
                numberSetting("功率表上限",keyPath:\.powerGaugeMaximum,unit:"W")
                numberSetting("速度表上限",keyPath:\.speedGaugeMaximum,unit:"km/h")
                Picker("速度来源",selection:binding(\.speedSource)){Text("GPS").tag("gps");Text("自动切换").tag("auto");Text("控制器").tag("controller")}
                numberSetting("速度校准",keyPath:\.speedCorrectionPercent,unit:"%")
                Toggle("骑行自动识别",isOn:binding(\.autoStartRide))
                Toggle("使用时保持屏幕常亮",isOn:binding(\.keepAwake))
                metricPicker
            }
            Section("轮胎与传动") {
                numberSetting("轮胎周长",keyPath:\.tireCircumferenceMM,unit:"mm")
                numberSetting("传动比",keyPath:\.reductionRatio,unit:"倍")
                LabeledContent("电机极对数"){TextField("留空按机械转速",value:binding(\.polePairs),format:.number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)}
            }
            Section("历史记录与备份") {
                LabeledContent("骑行记录"){Text("\(model.state.history.rides.count)")}
                LabeledContent("测速记录"){Text("\(model.state.history.speeds.count)")}
                Button("导出全部记录"){export(.all)}
                Button("导出骑行记录"){export(.ride)}
                Button("导出测速记录"){export(.speed)}
                Button("导入 JSON 备份",systemImage:"square.and.arrow.down",action:importFile)
            }
            Section("隐私与诊断") {
                Text("设备标识和读取数据仅保存在本机。甲胄读数尚未实车标定时将保留原始值，避免把未知缩放误当成可信电气读数。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("查看连接诊断",systemImage:"stethoscope"){showDiagnostics=true}
                Button("导出脱敏诊断",systemImage:"square.and.arrow.up",action:exportDiagnostics)
                Text("iOS \(UIDevice.current.systemVersion) · 应用 1.0").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .sheet(isPresented:$showDiagnostics) {
            NavigationStack { List {
                Section("电池") {
                    Text(model.bluetooth.notices[.battery] ?? "未连接")
                    Text("设备 \(model.bluetooth.connected[.battery] ?? "--")")
                    Text("遥测状态：\(diagnosticStatus(.battery))")
                }
                Section("控制器") {
                    Text(model.bluetooth.notices[.motor] ?? "未连接")
                    Text("设备 \(model.bluetooth.connected[.motor] ?? "--")")
                    Text("遥测状态：\(diagnosticStatus(.motor))")
                }
                Section("本次连接峰值") {
                    ForEach(Array(model.bluetooth.peakValues(.motor).keys.sorted()),id:\.self) { key in
                        LabeledContent(localizedRawLabel(key),value:model.bluetooth.peakValues(.motor)[key,default:0].formatted(.number.precision(.fractionLength(1))))
                    }
                    if model.bluetooth.peakValues(.motor).isEmpty { Text("暂无控制器遥测") }
                }
                Section("系统") { Text("蓝牙状态：\(bluetoothStateText)");Text("GPS 精度：\(model.location.accuracyM.map(String.init(describing:)) ?? "--")");Text("CoreBluetooth 使用私有设备标识符，iOS 不提供蓝牙 MAC 地址。") }
            }.navigationTitle("连接诊断").toolbar{ToolbarItem(placement:.topBarTrailing){Button("完成"){showDiagnostics=false}}} }
        }
    }
    private var bluetoothStateText: String {
        switch model.bluetooth.bluetoothState {
        case .unknown: "未知"
        case .resetting: "重置中"
        case .unsupported: "不支持"
        case .unauthorized: "未授权"
        case .poweredOff: "已关闭"
        case .poweredOn: "已开启"
        @unknown default: "未知"
        }
    }
    private func diagnosticStatus(_ role:Role)->String {
        if model.demo { return "演示" }
        return switch model.bluetooth.telemetryStatus(role) {
        case .waiting: "等待数据"
        case .live: "正常"
        case .stale: "超时"
        }
    }
    private func roleSection(_ role:Role)->some View {
        Picker(role == .battery ? "电池协议":"控制器协议",selection: role == .battery ? binding(\.batteryProfile):binding(\.controllerProfile)) {
            ForEach(role.profiles.keys.sorted(),id:\.self){key in Text(localizedProfileName(role:role,profile:key)).tag(key)}
        }
        .onChange(of:role == .battery ? model.state.settings.batteryProfile:model.state.settings.controllerProfile){_,_ in model.bluetooth.disconnect(role);model.settingsChanged()}
    }
    private var metricPicker:some View {
        DisclosureGroup("仪表项目") {
            ForEach(DashboardMetric.labels,id:\.0){key,label,unit in
                Toggle(isOn:Binding(get:{model.state.settings.dashboardKeys.contains(key)},set:{isOn in
                    var value=model.state.settings
                    if isOn && !value.dashboardKeys.contains(key){value.dashboardKeys.append(key)}
                    else if !isOn {value.dashboardKeys.removeAll{$0==key}}
                    if value.dashboardKeys.isEmpty {value.dashboardKeys=["speedKmh"]}
                    model.settingsStore.value=value
                    model.state.settings=value
                })){Text("\(label) · \(unit)")}
            }
        }
    }
    private func binding<T>(_ keyPath:WritableKeyPath<UserSettings,T>)->Binding<T> {
        Binding(get:{model.state.settings[keyPath:keyPath]},set:{newValue in
            var settings=model.state.settings;settings[keyPath:keyPath]=newValue
            model.settingsStore.value=settings;model.settingsChanged()
        })
    }
    private func numberSetting(_ title:String,keyPath:WritableKeyPath<UserSettings,Double>,unit:String)->some View {
        HStack{Text(title);Spacer();TextField(unit,value:binding(keyPath),format:.number.precision(.fractionLength(0...2))).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth:130);Text(unit).foregroundStyle(.secondary)}
    }
}

private struct DevicePicker:View {
    @Bindable var model:AppModel
    let role:Role
    var classic:Bool=false
    var body:some View {
        VStack(alignment:.leading,spacing:8){Text("附近的\(role.title)").font(.headline)
            ForEach(model.bluetooth.nearby[role,default:[]]){device in Button{model.connect(device,role:role)}label:{HStack{Image(systemName:role == .motor ? "bolt.car":"battery.100percent");VStack(alignment:.leading){Text(device.name).font(.subheadline.weight(.medium));Text(device.suggestion.map{localizedProfileName(role: role, profile: $0)} ?? "点按后选择协议").font(.caption).foregroundStyle(.secondary)};Spacer();Text("\(device.rssi) dBm").font(.caption2.monospaced()).foregroundStyle(.tertiary)}.contentShape(Rectangle())}.buttonStyle(.plain).padding(7)}
        }.frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:classic)
    }
}

private struct InstrumentMetricCard:View {
    let instrument:Instrument
    let reading:Reading?
    let classic:Bool
    private var style:(title:String,unit:String,digits:Int,icon:String,color:Color) { instrument.style }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                Image(systemName:style.icon).font(.caption.weight(.semibold)).foregroundStyle(style.color)
                Text(style.title).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text(instrument.formatted(instrument.number(reading)))
                    .font(.system(size:25,weight:.medium,design:.rounded).monospacedDigit())
                    .minimumScaleFactor(0.58).lineLimit(1)
                Text(style.unit).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth:.infinity,minHeight:74,alignment:.leading)
        .hudCard(classic:classic)
        .accessibilityElement(children:.combine)
    }
}

private struct MetricRow:View {
    let title:String;let value:String;let unit:String
    var body:some View{HStack{VStack(alignment:.leading,spacing:5){Text(title).font(.caption).foregroundStyle(.secondary);HStack(alignment:.firstTextBaseline,spacing:3){Text(value).font(.title3.monospacedDigit().weight(.medium));Text(unit).font(.caption2).foregroundStyle(.secondary)}};Spacer(minLength:0)}.frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:false)}
}
private struct BigMetric:View {
    let title:String;let value:String;let unit:String;let icon:String
    var body:some View{VStack(alignment:.leading,spacing:8){Label(title,systemImage:icon).font(.caption.weight(.medium)).foregroundStyle(.secondary);HStack(alignment:.firstTextBaseline,spacing:3){Text(value).font(.system(size:31,weight:.medium,design:.rounded).monospacedDigit()).minimumScaleFactor(0.55).lineLimit(1);Text(unit).font(.caption).foregroundStyle(.secondary)}}.frame(maxWidth:.infinity,alignment:.leading).hudCard(classic:false)}
}
private struct RideRow:View {
    let record:RideRecord
    var body:some View{HStack{Image(systemName:"bicycle").font(.title3).foregroundStyle(.cyan).frame(width:38);VStack(alignment:.leading,spacing:4){Text(Date(timeIntervalSince1970:Double(record.startTime)/1000),format:.dateTime.year().month(.abbreviated).day().hour().minute()).font(.subheadline.weight(.medium));Text(String(format:"%.2f km · 最高 %.0f km/h",record.distanceKm,record.maxSpeedKmh)).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)}.padding(12).background(.background,in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).stroke(.quaternary))}
}
private struct RideDetail:View {
    let record:RideRecord
    var body:some View{NavigationStack{ScrollView{VStack(alignment:.leading,spacing:12){HStack{MetricRow(title:"里程",value:String(format:"%.2f",record.distanceKm),unit:"km");MetricRow(title:"最高速度",value:String(format:"%.0f",record.maxSpeedKmh),unit:"km/h")};HStack{MetricRow(title:"骑行时间",value:Duration.seconds(Double(record.ridingDurationMs)/1000).formatted(.time(pattern:.hourMinuteSecond)),unit:"");MetricRow(title:"耗电",value:record.consumedWh.map{String(format:"%.0f",$0)} ?? "--",unit:"Wh")};if record.track.count>1 {TrackMap(points:record.track,interactive:true).frame(height:310).clipShape(RoundedRectangle(cornerRadius:15))};if !record.telemetry.isEmpty {Chart(record.telemetry){point in LineMark(x:.value("时间",point.timestamp),y:.value("速度",point.speedKmh)).foregroundStyle(.cyan);LineMark(x:.value("时间",point.timestamp),y:.value("电压",point.voltageV ?? 0)).foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth:1,dash:[4,4]))}.frame(height:180).hudCard(classic:false)}}.padding()}.navigationTitle("骑行详情").toolbar{ToolbarItem(placement:.topBarTrailing){Button("完成"){dismiss()}}}}}
    @Environment(\.dismiss) private var dismiss
}
private struct TrackMap:View {
    let points:[TrackPoint];let interactive:Bool
    @State private var camera:MapCameraPosition = .automatic
    var body:some View {
        Map(position:$camera,interactionModes:interactive ? .all:[]) {
            if points.count>1 {MapPolyline(coordinates:points.map{CLLocationCoordinate2D(latitude:$0.latitude,longitude:$0.longitude)}).stroke(.cyan,lineWidth:4)}
            if let first=points.first {Annotation("起点",coordinate:.init(latitude:first.latitude,longitude:first.longitude)){Image(systemName:"location.circle.fill").font(.title2).foregroundStyle(.green).background(.white,in:Circle())}}
            if let last=points.last,last.timestamp != points.first?.timestamp {Annotation("",coordinate:.init(latitude:last.latitude,longitude:last.longitude)){Image(systemName:"flag.circle.fill").font(.title2).foregroundStyle(.red).background(.white,in:Circle())}}
        }.mapStyle(.standard(elevation:.flat,pointsOfInterest:.excludingAll,showsTraffic:false)).mapControls{MapCompass();MapScaleView()}.accessibilityLabel("骑行 GPS 轨迹地图")
    }
}
private struct Semicircle:Shape {
    var ratio:Double
    func path(in rect:CGRect)->Path {
        var path=Path()
        let side=min(rect.width,rect.height*2)
        let bounds=CGRect(x:(rect.width-side)/2,y:8,width:side,height:side)
        path.addArc(center:CGPoint(x:bounds.midX,y:bounds.midY),radius:side/2,startAngle:.degrees(180),endAngle:.degrees(0),clockwise:false)
        guard ratio>0 else{return path}
        var active=Path();active.addArc(center:CGPoint(x:bounds.midX,y:bounds.midY),radius:side/2,startAngle:.degrees(180),endAngle:.degrees(180+180*ratio),clockwise:false)
        return active
    }
}
private extension View {
    func hudCard(classic:Bool)->some View {
        self.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(classic ? Color(red:0.11,green:0.125,blue:0.115):Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:classic ? 8:18,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:classic ? 8:18,style:.continuous).stroke(classic ? Color.white.opacity(0.07):Color.primary.opacity(0.035),lineWidth:1))
    }
}
private func metricIcon(_ key:String)->String {
    switch key {case "speedKmh":"speedometer";case "voltageV","busVoltageV":"bolt.fill";case "currentA","busCurrentA":"arrow.left.arrow.right";case "powerW":"bolt.circle.fill";case "soc":"battery.75percent";case "motorRpm":"gearshape.2";case "cellDeltaMv":"arrow.up.arrow.down";default:"circle.grid.2x2"}
}
#if CLASSIC_UI
private let isClassicBuild=true
#else
private let isClassicBuild=false
#endif
private func cellColor(_ value:Double,cells:[Double])->Color {
    if value==cells.max(){return .orange}
    if value==cells.min(){return .cyan}
    return .blue
}
private func localizedControllerStatus(_ value: String) -> String {
    value.replacingOccurrences(of: "BMS", with: "电池管理系统", options: .caseInsensitive)
}
private func localizedProfileName(role: Role, profile: String) -> String {
    role.profiles[profile] ?? profile
}
private func localizedHardwareText(_ value: String) -> String {
    value.replacingOccurrences(of: "BMS", with: "电池管理系统", options: .caseInsensitive)
}
private func localizedRawLabel(_ key: String) -> String {
    let labels = [
        "busVoltageV": "母线电压", "busCurrentA": "母线电流", "motorRpm": "电机转速",
        "motorTemperatureC": "电机温度", "phaseCurrentSingleA": "相线电流", "mosTemperatureC": "功率管温度",
        "controllerTemperatureC": "控制器温度", "controllerSpeedKmh": "控制器速度",
        "controllerSupplyVoltageV": "控制器供电电压", "throttlePercent": "转把开度",
        "powerW": "功率", "rawFaultCode": "原始故障码", "gearText": "档位"
    ]
    return labels[key] ?? "其他参数"
}
