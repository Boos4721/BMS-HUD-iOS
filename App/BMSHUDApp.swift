import SwiftUI
import SwiftData

@main struct BMSHUDApp: App {
    @State private var model: AppModel
    init() {
        do { _model=State(initialValue:try AppModel()) }
        catch { fatalError("Unable to initialize local history: \(error)") }
    }
    var body:some Scene {
        WindowGroup {
            HUDRoot(model:model)
                .modelContainer(model.historyStore.container)
        }
    }
}
