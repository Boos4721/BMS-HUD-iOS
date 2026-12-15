import SwiftUI
import SwiftData

@main struct BMSHUDApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var phase
    init() {
        do { _model=State(initialValue:try AppModel()) }
        catch { fatalError("Unable to initialize local history: \(error)") }
    }
    var body:some Scene {
        WindowGroup {
            HUDRoot(model:model)
                .modelContainer(model.historyStore.container)
                .onChange(of:phase){_,newPhase in
                    UIApplication.shared.isIdleTimerDisabled=model.state.settings.keepAwake && newPhase == .active
                    if newPhase == .active { model.settingsChanged() }
                }
        }
    }
}
