import Foundation
import SwiftData
import BMSCore

@Model final class StoredHistory {
    @Attribute(.unique) var id: String
    var payload: Data
    init(payload: Data) { id = "all"; self.payload = payload }
}

@MainActor final class HistoryStore {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    init() throws {
        let schema = Schema([StoredHistory.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema)])
    }
    func load() -> HistoryArchive {
        guard let row = try? context.fetch(FetchDescriptor<StoredHistory>()).first,
              let archive = try? JSONDecoder().decode(HistoryArchive.self, from: row.payload) else { return .init() }
        return archive
    }
    func save(_ archive: HistoryArchive) {
        guard let data = try? JSONEncoder().encode(archive),
              let rows = try? context.fetch(FetchDescriptor<StoredHistory>()) else { return }
        let row = rows.first
        if let row { row.payload = data } else { context.insert(StoredHistory(payload: data)) }
        try? context.save()
    }
}
