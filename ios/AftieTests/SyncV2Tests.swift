import AftieCore
import Foundation
import SwiftData
import Testing
@testable import Aftie

/// One phone: its own store, sync engine and write path, talking to a shared fake server.
@MainActor
final class Device {
    let container: ModelContainer
    let sync: SyncEngine
    let store: ShowStore

    init(user: UUID, backend: FakeBackend) throws {
        container = try AftieSchema.container(inMemory: true)
        sync = SyncEngine(context: container.mainContext, backend: backend)
        store = ShowStore(userID: user, context: container.mainContext, backend: backend, sync: sync, widget: WidgetBridge())
    }

    var ctx: ModelContext { container.mainContext }
    func entries() -> [Entry] { (try? ctx.fetch(FetchDescriptor<Entry>())) ?? [] }
    func pending() -> [PendingMutation] { (try? ctx.fetch(FetchDescriptor<PendingMutation>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [] }
    func entry(_ id: UUID) -> Entry? { ctx.entry(id: id) }
}

enum Catalog {
    /// A shared-catalog show `days` from today (negative = past).
    static func show(_ artist: String, days: Int, venue: String = "Brixton Academy", songs: Int = 0) -> CatalogEventDTO {
        CatalogEventDTO(eventID: UUID(), setlistfmID: nil, type: .show, name: artist, startsOn: ShowDay.today().adding(days: days),
                        artist: .init(id: UUID(), name: artist),
                        venue: .init(id: UUID(), name: venue, city: "London", region: nil, country: "GB"), songCount: songs)
    }
}

/// Sync v2 (ARCHITECTURE §5.2–5.3, M2 acceptance): batching, idempotency, field-level merge,
/// resurrection, incremental pull, tombstones, resync, coalescing, dead letters, lifetime.
@MainActor
@Suite("Sync v2", .serialized)
struct SyncV2Tests {
    let user = UUID()
    let backend = FakeBackend()

    private func seeded(_ shows: [CatalogEventDTO]) async {
        for s in shows { await backend.seed(event: FakeBackend.event(from: s)) }
    }

    @Test func theOutboxGoesOutInBatchesOfAtMostAHundred() async throws {
        let phone = try Device(user: user, backend: backend)
        let shows = (0..<125).map { Catalog.show("Act \($0)", days: 10 + $0) }
        await seeded(shows)
        await backend.setOnline(false)
        for s in shows { try phone.store.add(s) }
        #expect(phone.pending().count == 250, "an insert and a show_added per show")

        await backend.setOnline(true)
        await phone.sync.sync()
        let calls = await backend.applyCalls
        let sizes = await backend.batchSizes
        #expect(calls == 3, "250 ops in 3 requests, not 250")
        #expect(sizes == [100, 100, 50])
        #expect(phone.pending().isEmpty)
        #expect(await backend.serverEntries().count == 125)
        #expect(phone.entries().count == 125, "the big pull merged off the main actor without losing anything")
        await phone.sync.shutdown()
    }

    @Test func aLostResponseIsResentWithoutBeingAppliedTwice() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Wet Leg", days: 20)
        await seeded([show])
        // Queue the outbox rows directly: no kicked sync may race the lost response.
        let row = EntryRow(id: UUID(), userID: user, eventID: show.eventID, status: .going, rating: nil, caption: nil,
                           setsSeen: [], isPrivate: true, addedVia: "search")
        phone.ctx.insert(try PendingMutation(mutation: .upsertEntry(row)))
        phone.ctx.insert(try PendingMutation(mutation: .track(AnalyticsRow(userID: user, name: "show_added", properties: [:],
                                                                             occurredAt: .now))))
        try phone.ctx.save()
        await backend.loseNextResponse()
        await phone.sync.sync()
        #expect(phone.pending().count == 2, "the batch stays queued when the reply is lost")

        await phone.sync.sync()
        #expect(phone.pending().isEmpty)
        let pushed = await backend.pushed
        #expect(pushed.count == 2, "the server applied each mutation id exactly once")
        let added = await backend.analytics.filter { $0.name == "show_added" }
        #expect(added.count == 1)
        #expect(await backend.serverEntries().count == 1)
        await phone.sync.shutdown()
    }

    @Test func ratingOnOnePhoneAndALineOnAnotherBothSurvive() async throws {
        let a = try Device(user: user, backend: backend)
        let b = try Device(user: user, backend: backend)
        let show = Catalog.show("Fontaines D.C.", days: -2)
        await seeded([show])
        let entry = try a.store.add(show)
        await a.sync.sync()
        await b.sync.sync()
        let onB = try #require(b.entry(entry.id), "B pulled A's show")

        await backend.setOnline(false)
        try a.store.rate(entry, 8)
        try b.store.updateRecap(onB, rating: onB.rating, caption: "Loud. Perfect.")
        await a.sync.drain()
        await b.sync.drain()
        await backend.setOnline(true)

        await b.sync.sync()
        await a.sync.sync()
        await b.sync.sync()
        #expect(a.entry(entry.id)?.rating == 8)
        #expect(a.entry(entry.id)?.caption == "Loud. Perfect.")
        #expect(b.entry(entry.id)?.rating == 8)
        #expect(b.entry(entry.id)?.caption == "Loud. Perfect.")
        let server = await backend.serverEntry(entry.id)
        #expect(server?.rating == 8 && server?.caption == "Loud. Perfect.", "field-level patches, not whole-row last write wins")
        await a.sync.shutdown()
        await b.sync.shutdown()
    }

    @Test func anEditAfterARemoteDeleteResurrectsTheShow() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Big Thief", days: -5)
        await seeded([show])
        let entry = try phone.store.add(show)
        await phone.sync.sync()

        await backend.remoteDelete(entryID: entry.id) // another device removed it first
        try phone.store.rate(entry, 9)
        await phone.sync.sync()

        let server = await backend.serverEntry(entry.id)
        #expect(server?.rating == 9, "the patch came back gone and was re-sent as an insert")
        #expect(phone.entry(entry.id)?.rating == 9, "the tombstone didn't delete the resurrected show")
        let tracked = await backend.analytics
        #expect(tracked.contains { $0.properties["fields"] == "resurrected" })
        await phone.sync.shutdown()
    }

    @Test func anIncrementalPullTransfersOnlyWhatChanged() async throws {
        let phone = try Device(user: user, backend: backend)
        let shows = [Catalog.show("A", days: 3), Catalog.show("B", days: 4), Catalog.show("C", days: -4)]
        await seeded(shows)
        var ids: [UUID] = []
        for s in shows { ids.append(try phone.store.add(s).id) }
        await phone.sync.sync()

        await backend.remoteEdit(entryID: ids[2], caption: .some("Edited on the iPad"))
        await phone.sync.sync()
        #expect(await backend.lastPullSince > 0, "pulled from the cursor, not from zero")
        #expect(await backend.lastPullEntryCount == 1)
        #expect(phone.entry(ids[2])?.caption == "Edited on the iPad")
        await phone.sync.shutdown()
    }

    @Test func tombstonesDeleteAndAPrunedCursorResyncs() async throws {
        let phone = try Device(user: user, backend: backend)
        let shows = [Catalog.show("One", days: 6), Catalog.show("Two", days: 7), Catalog.show("Three", days: 8)]
        await seeded(shows)
        var ids: [UUID] = []
        for s in shows { ids.append(try phone.store.add(s).id) }
        await phone.sync.sync()

        await backend.remoteDelete(entryID: ids[0])
        await phone.sync.sync()
        #expect(phone.entry(ids[0]) == nil, "the tombstone propagated")

        await backend.remoteDelete(entryID: ids[1])
        await backend.pruneTombstones() // that tombstone is past retention: the cursor is too old
        let pullsBefore = await backend.pullCalls
        await phone.sync.sync()
        #expect(await backend.pullCalls >= pullsBefore + 2, "resync answer, then a full pull")
        #expect(phone.entry(ids[1]) == nil, "mark-and-sweep removed what the full pull didn't contain")
        #expect(phone.entry(ids[2]) != nil)
        await phone.sync.shutdown()
    }

    @Test func aPullNeverOverwritesADirtyFieldButTakesTheRest() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Wednesday", days: -3)
        await seeded([show])
        let entry = try phone.store.add(show)
        await phone.sync.sync()

        await backend.setOnline(false)
        try phone.store.rate(entry, 7)
        await phone.sync.drain()
        let event = try #require(entry.event)
        let remote = ChangeSet(entries: [ChangeSet.EntryChange(id: entry.id, userID: user, eventID: event.id, status: .attended,
                                                               rating: 2, caption: "From the iPad", rowVersion: 999)])
        try SyncMerge.apply(remote, in: phone.ctx)
        #expect(entry.rating == 7, "the pending rating wins until it syncs")
        #expect(entry.caption == "From the iPad", "untouched fields still take the server's value")
        await phone.sync.shutdown()
    }

    @Test func editsCoalesceAndAnUnsentAddThenRemoveSendsNothing() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Idles", days: -10)
        let other = Catalog.show("Wilco", days: 30)
        await seeded([show, other])
        await backend.setOnline(false)

        let entry = try phone.store.add(show)
        try phone.store.rate(entry, 6)
        try phone.store.updateRecap(entry, rating: 6, caption: "Joyous")
        let kinds = phone.pending().map(\.kind)
        #expect(kinds.filter { $0 == "upsertEntry" }.count == 1, "patches fold into the unsent insert")
        #expect(!kinds.contains("patchEntry"))

        let doomed = try phone.store.add(other)
        try phone.store.delete(doomed)
        #expect(!phone.pending().contains { $0.entryID == doomed.id }, "nothing to send for a show the server never saw")

        await backend.setOnline(true)
        await phone.sync.sync()
        try phone.store.rate(entry, 4)
        try phone.store.rate(entry, 5)
        try phone.store.updateRecap(entry, rating: 5, caption: "Joyous, loud")
        // The kicked syncs may already have sent some of these; whatever is still queued is one patch.
        let patches = phone.pending().filter { $0.kind == "patchEntry" }
        #expect(patches.count <= 1)
        await phone.sync.sync()

        let pushed = await backend.pushed
        #expect(!pushed.contains { $0.entryID == doomed.id })
        let server = await backend.serverEntry(entry.id)
        #expect(server?.rating == 5)
        #expect(server?.caption == "Joyous, loud")
        await phone.sync.shutdown()
    }

    @Test func aRejectedOpIsDeadLetteredWithoutBlockingTheRest() async throws {
        let phone = try Device(user: user, backend: backend)
        let unknown = Catalog.show("Nobody", days: 9) // never seeded: the server refuses it
        let known = Catalog.show("Somebody", days: 9)
        await seeded([known])
        await backend.setOnline(false)
        try phone.store.add(unknown)
        try phone.store.add(known)
        await backend.setOnline(true)
        await phone.sync.sync()
        #expect(phone.pending().isEmpty, "the refused op doesn't wedge the queue")
        let server = await backend.serverEntries()
        #expect(server.map(\.event.id) == [known.eventID])
        await phone.sync.shutdown()
    }

    @Test func aStoppedEngineNeverTouchesItsStoreAgain() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Phoebe Bridgers", days: 40)
        await seeded([show])
        try phone.store.add(show) // kicks a sync
        await phone.sync.shutdown()
        #expect(!phone.sync.isSyncing)
        let before = phone.pending().count
        phone.sync.kick()
        await phone.sync.sync()
        await phone.sync.drain()
        #expect(phone.pending().count == before, "after shutdown nothing runs")
    }
}

/// ARCHITECTURE §2.2: a big merge runs on `BackgroundStore`, and the main context sees it.
@MainActor
@Suite("Background merge visibility", .serialized)
struct BackgroundMergeVisibilityTests {
    @Test func aThousandShowsMergeOffMainAndAppearOnMain() async throws {
        let user = UUID()
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let seed: [EntryDTO] = (0..<1_000).map { i in
            let event = EventDTO(id: UUID(), type: .show, name: "Act \(i)", startsOn: ShowDay.today().adding(days: -i - 1), endsOn: nil,
                                 externalIDs: nil, createdBy: nil,
                                 venue: VenueDTO(id: UUID(), name: "Room \(i % 20)", city: "London", region: nil, country: nil,
                                                 lat: nil, lng: nil, externalIDs: nil, createdBy: nil),
                                 lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: UUID(), name: "Act \(i)", externalIDs: nil,
                                                                                        createdBy: nil))])
            return EntryDTO(id: UUID(), userID: user, status: .attended, rating: i % 10 + 1, caption: nil, setsSeen: [], isPrivate: true,
                            createdAt: created, updatedAt: created, event: event)
        }
        let backend = FakeBackend(seedEntries: seed)
        let phone = try Device(user: user, backend: backend)
        let clock = ContinuousClock()
        let elapsed = await clock.measure { await phone.sync.sync() }
        print("PERF sync+merge 1,000 shows: \(elapsed)")
        // Was ~9s (a fetch per new row on a context full of unsaved inserts). The device target is
        // < 500ms; the CI simulator runs suites in parallel on shared runners, so the gate is wider.
        #expect(elapsed < LargeMergePerformanceTests.ciBudget, "1,000 shows synced and merged in \(elapsed)")

        #expect(phone.entries().count == 1_000, "visible on the main context")
        let fresh = ModelContext(phone.container)
        #expect((try fresh.fetchCount(FetchDescriptor<Entry>())) == 1_000, "and in the store")
        let sample = try #require(seed.first)
        #expect(phone.entry(sample.id)?.rating == sample.rating)
        #expect(phone.entry(sample.id)?.event?.headliner?.name == "Act 0")
        #expect(SyncMerge.cursor(in: phone.ctx) > 0, "the cursor was committed with the last chunk")
        await phone.sync.shutdown()
    }
}

/// DESIGN §3.11: remove at once, undo for six seconds, then the delete goes.
@MainActor
@Suite("Undo removal", .serialized)
struct UndoRemovalTests {
    let user = UUID()
    let backend = FakeBackend()

    @Test func theDeleteWaitsForTheUndoWindowAndUndoRestoresTheShow() async throws {
        let phone = try Device(user: user, backend: backend)
        let show = Catalog.show("Beabadoobee", days: -14)
        await backend.seed(event: FakeBackend.event(from: show))
        let entry = try phone.store.add(show)
        try phone.store.updateRecap(entry, rating: 9, caption: "Glue song, mid-set")
        await phone.sync.sync()
        let id = entry.id

        try phone.store.remove(entry, undoWindow: 60)
        #expect(phone.entry(id) == nil, "gone from the phone at once")
        #expect(phone.store.lastRemoval?.entryID == id)
        await phone.sync.sync()
        #expect(await backend.serverEntry(id) != nil, "the server delete is held while undo is possible")
        await backend.remoteEdit(entryID: id, caption: .some("Glue song, mid-set"))
        await phone.sync.sync()
        #expect(phone.entry(id) == nil, "a pull can't bring it back during the window")

        try phone.store.undoRemoval()
        let back = try #require(phone.entry(id))
        #expect(back.rating == 9)
        #expect(back.caption == "Glue song, mid-set")
        await phone.sync.sync()
        #expect(await backend.serverEntry(id)?.rating == 9)
        #expect(phone.pending().isEmpty)
        await phone.sync.shutdown()
    }

    @Test func whenTheWindowClosesTheDeleteIsSent() async throws {
        let phone = try Device(user: user, backend: backend)
        let entry = try phone.store.addManual(title: "Cousin's band", venueName: "The Barn", city: nil,
                                              date: ShowDay.today().adding(days: -1), status: .attended)
        await phone.sync.sync()
        let id = entry.id
        try phone.store.remove(entry, undoWindow: 60)
        phone.store.flushRemovals()
        await phone.sync.sync()
        #expect(await backend.serverEntry(id) == nil)
        #expect(phone.store.lastRemoval == nil)
        #expect(phone.pending().isEmpty)
        await phone.sync.shutdown()
    }
}

/// The Wave B perf item: merging a big pull must not cost a fetch per row. Measures the merge alone
/// (no fake server), on the background store, page by page as `SyncEngine` does.
@MainActor
@Suite("Large merge performance", .serialized)
struct LargeMergePerformanceTests {
    /// CI-simulator budget for 1,000 shows. Device target (ARCHITECTURE §7.1): < 500ms.
    static let ciBudget: Duration = .seconds(3)
    static let mergeBudget: Duration = .milliseconds(2_000)

    static func pages(user: UUID, shows: Int, pageSize: Int = SyncEngine.pullPageSize) -> [ChangeSet] {
        var venues: [ChangeSet.VenueChange] = []
        var artists: [ChangeSet.ArtistChange] = []
        var events: [ChangeSet.EventChange] = []
        var entries: [ChangeSet.EntryChange] = []
        let rooms = (0..<20).map { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", 900_000 + $0))! }
        for (i, id) in rooms.enumerated() {
            venues.append(ChangeSet.VenueChange(id: id, name: "Room \(i)", city: "London", region: nil, country: "GB", createdBy: nil))
        }
        for i in 0..<shows {
            let artist = UUID(), event = UUID()
            artists.append(ChangeSet.ArtistChange(id: artist, name: "Act \(i)", createdBy: nil))
            events.append(ChangeSet.EventChange(id: event, type: .show, name: "Act \(i)", venueID: rooms[i % rooms.count],
                                                startsOn: ShowDay.today().adding(days: -i - 1), endsOn: nil, externalIDs: [:],
                                                createdBy: nil, rowVersion: Int64(i + 1),
                                                lineup: [ChangeSet.EventChange.Slot(artistID: artist, billingOrder: 0)]))
            entries.append(ChangeSet.EntryChange(id: UUID(), userID: user, eventID: event, status: .attended, rating: i % 10 + 1,
                                                 caption: nil, rowVersion: Int64(shows + i + 1)))
        }
        var out: [ChangeSet] = []
        var start = 0
        while start < shows {
            let end = min(start + pageSize, shows)
            var page = ChangeSet(entries: Array(entries[start..<end]))
            page.events = Array(events[start..<end])
            page.artists = Array(artists[start..<end])
            page.venues = start == 0 ? venues : []
            out.append(page)
            start = end
        }
        return out
    }

    @Test func aThousandShowsMergeWithinBudget() async throws {
        let user = UUID()
        let container = try AftieSchema.container(inMemory: true)
        let store = await BackgroundStore.make(container)
        let pages = Self.pages(user: user, shows: 1_000)
        let clock = ContinuousClock()
        let elapsed = try await clock.measure {
            for (i, page) in pages.enumerated() {
                _ = try await store.apply(page, cursor: i == pages.count - 1 ? 2_000 : nil, sweepKeeping: nil)
            }
        }
        print("PERF merge 1,000 shows (\(pages.count) pages, background store): \(elapsed)")
        let ctx = ModelContext(container)
        #expect(try ctx.fetchCount(FetchDescriptor<Entry>()) == 1_000)
        #expect(try ctx.fetchCount(FetchDescriptor<LiveEvent>()) == 1_000)
        #expect(try ctx.fetchCount(FetchDescriptor<Venue>()) == 20, "venues shared across pages are not duplicated")
        #expect(elapsed < Self.mergeBudget, "merged 1,000 shows in \(elapsed)")

        // A second pull of the same rows (nothing new) must be cheap too: every row is found, none inserted.
        let again = try await clock.measure {
            for page in pages { _ = try await store.apply(page, cursor: nil, sweepKeeping: nil) }
        }
        print("PERF re-merge 1,000 unchanged shows: \(again)")
        #expect(try ctx.fetchCount(FetchDescriptor<Entry>()) == 1_000)
        #expect(again < Self.mergeBudget)
    }
}
