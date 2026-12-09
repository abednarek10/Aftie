import AftieCore
import Foundation
import SwiftData
import Testing
@testable import Aftie

/// Acceptance: "Airplane mode: app opens, shows cached shows, queues edits and syncs on reconnect."
@MainActor
@Suite("Offline sync", .serialized)
struct OfflineSyncTests {
    let user = UUID()
    let container: ModelContainer
    let backend = FakeBackend()
    let sync: SyncEngine
    let store: ShowStore

    init() throws {
        container = try AftieSchema.container(inMemory: true)
        sync = SyncEngine(context: container.mainContext, backend: backend)
        store = ShowStore(userID: user, context: container.mainContext, backend: backend, sync: sync, widget: WidgetBridge())
    }

    private var ctx: ModelContext { container.mainContext }
    private func entries() -> [Entry] { (try? ctx.fetch(FetchDescriptor<Entry>())) ?? [] }
    private func pending() -> Int { (try? ctx.fetchCount(FetchDescriptor<PendingMutation>())) ?? 0 }
    private func future(_ days: Int) -> ShowDay { ShowDay.today().adding(days: days) }

    @Test func addingOfflineIsInstantAndQueued() async throws {
        await backend.setOnline(false)
        let entry = try store.addManual(title: "Big Thief", venueName: "Forest Hills", city: "Queens", date: future(20), status: .going)

        #expect(entries().count == 1)
        #expect(entry.status == .going)
        #expect(pending() == 3) // manual event, entry, show_added
        await sync.sync()
        #expect(sync.isOffline)
        #expect(pending() == 3)
        #expect(entries().count == 1, "local data survives a failed sync")
    }

    @Test func reconnectFlushesInOrderAndKeepsTheShow() async throws {
        await backend.setOnline(false)
        let entry = try store.addManual(title: "Big Thief", venueName: nil, city: nil, date: future(20), status: .going)
        try store.updateRecap(entry, rating: nil, caption: "can't wait") // queued edit while offline
        await sync.sync()

        await backend.setOnline(true)
        await sync.sync()

        #expect(pending() == 0)
        let pushed = await backend.pushed
        let kinds = pushed.map(\.kind)
        #expect(kinds.first == "upsertManualEvent", "catalog rows before the entry that references them")
        #expect(kinds.filter { $0 == "upsertEntry" }.count == 1, "edits coalesce into one upsert")
        let server = await backend.serverEntries()
        #expect(server.count == 1)
        #expect(server.first?.caption == "can't wait")
        #expect(entries().count == 1, "pull didn't drop the freshly pushed show")
        let tracked = await backend.analytics
        let names = tracked.map(\.name)
        #expect(names.contains("show_added"))
        #expect(names.contains("entry_edited"))
    }

    @Test func pullNeverClobbersUnsyncedLocalEdits() async throws {
        let entry = try store.addManual(title: "Wednesday", venueName: nil, city: nil, date: future(-3), status: .attended)
        await sync.sync()
        #expect(pending() == 0)

        await backend.setOnline(false)
        try store.updateRecap(entry, rating: 9, caption: "loud")
        // Simulate a pull that returns the stale server copy.
        let stale = await backend.serverEntries()
        sync.merge(stale)
        #expect(entry.rating == 9)
        #expect(entry.caption == "loud")
        // updateRecap kicked a background sync; let it finish before the in-memory container goes away.
        await sync.sync()
        #expect(entry.rating == 9)
    }

    @Test func deletesFromAnotherDeviceArrive() async throws {
        let entry = try store.addManual(title: "MJ Lenderman", venueName: nil, city: nil, date: future(5), status: .going)
        await sync.sync()
        await backend.remoteDelete(entryID: entry.id)
        await sync.sync()
        #expect(entries().isEmpty)
    }

    @Test func searchAddRecordsSourceAndStatus() async throws {
        let r = SearchResultDTO(
            eventID: UUID(), setlistfmID: "abc", type: .show, name: "Radiohead", startsOn: ShowDay(iso: "2017-07-01")!,
            artist: .init(id: UUID(), name: "Radiohead"),
            venue: .init(id: UUID(), name: "Heaton Park", city: "Manchester", region: nil, country: "UK"), songCount: 24
        )
        await backend.setResults([r])
        _ = try await store.search("radiohead", status: .attended)
        // Even if the user left the toggle on "Going", a past show is recorded as attended.
        let entry = try store.add(r, status: .going)
        #expect(entry.status == .attended)
        #expect(try store.add(r, status: .attended).id == entry.id, "adding twice is idempotent")
        await sync.sync()
        let tracked = await backend.analytics
        let shown = tracked.first { $0.name == "show_added" }
        #expect(shown?.properties == ["status": "attended", "source": "search"])
    }

    @Test func promotesFinishedShowsAndQueuesTheFlip() async throws {
        let entry = try store.addManual(title: "Phish", venueName: nil, city: nil, date: future(1), status: .going)
        await sync.sync()
        #expect(store.promoteFinishedShows(today: future(1)) == 0)
        #expect(store.promoteFinishedShows(today: future(2)) == 1)
        #expect(entry.status == .attended)
        await sync.sync()
        let server = await backend.serverEntries()
        #expect(server.first?.status == .attended)
    }

    @Test func deletingAManualShowRemovesItEverywhere() async throws {
        let entry = try store.addManual(title: "Waxahatchee", venueName: "Pabst", city: "Milwaukee", date: future(9), status: .going)
        await sync.sync()
        try store.delete(entry)
        #expect(entries().isEmpty)
        await sync.sync()
        let server = await backend.serverEntries()
        #expect(server.isEmpty)
    }
}
