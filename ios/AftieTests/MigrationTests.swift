import AftieCore
import Foundation
import SwiftData
import Testing
@testable import Aftie

/// ARCHITECTURE §5.5: a Stage 1 store (opened unversioned from the V1 model list) migrates to V2
/// with every show, the unsynced outbox and cached setlists intact.
@MainActor
@Suite("Schema migration", .serialized)
struct MigrationTests {
    let user = UUID()
    let entryID = UUID()
    let eventID = UUID()

    private func tempStore() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aftie-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("store.sqlite")
    }

    private var legacyRow: EntryRow {
        EntryRow(id: entryID, userID: user, eventID: eventID, status: .attended, rating: 9, caption: "Chaise Longue twice",
                 setsSeen: [], isPrivate: true)
    }

    /// Writes a store exactly as Stage 1 would have: same models, one unsynced edit in the outbox.
    private func writeStage1Store(at url: URL, versioned: Bool) throws {
        let schema = versioned
            ? Schema(versionedSchema: AftieSchemaV1.self)
            : Schema([AftieSchemaV1.LocalProfile.self, AftieSchemaV1.Venue.self, AftieSchemaV1.Artist.self,
                      AftieSchemaV1.LiveEvent.self, AftieSchemaV1.LineupSlot.self, AftieSchemaV1.Entry.self,
                      AftieSchemaV1.PendingMutation.self, AftieSchemaV1.CachedSetlist.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let ctx = ModelContext(container)
        let venue = AftieSchemaV1.Venue(id: UUID(), name: "O2 Academy Brixton", city: "London", isPrivate: false)
        let artist = AftieSchemaV1.Artist(id: UUID(), name: "Wet Leg", isPrivate: false)
        let event = AftieSchemaV1.LiveEvent(id: eventID, typeRaw: "show", name: "Wet Leg", venue: venue, startsOn: "2026-03-14",
                                            isPrivate: false)
        ctx.insert(venue)
        ctx.insert(artist)
        ctx.insert(event)
        ctx.insert(AftieSchemaV1.LineupSlot(event: event, artist: artist, billingOrder: 0))
        ctx.insert(AftieSchemaV1.Entry(id: entryID, userID: user, event: event, statusRaw: "attended", rating: 9,
                                       caption: "Chaise Longue twice"))
        ctx.insert(AftieSchemaV1.PendingMutation(id: UUID(), createdAt: .now, kind: "upsertEntry", entryID: entryID,
                                                 payload: try Mutation.encoder.encode(Mutation.upsertEntry(legacyRow))))
        ctx.insert(AftieSchemaV1.CachedSetlist(eventID: eventID, payload: Data("{\"sets\":[],\"url\":null,\"attribution\":null}".utf8),
                                               fetchedAt: .now))
        try ctx.save()
    }

    private func assertMigrated(_ url: URL) throws {
        let container = try AftieSchema.container(url: url)
        let ctx = ModelContext(container)

        let entries = try ctx.fetch(FetchDescriptor<Entry>())
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.id == entryID)
        #expect(entry.rating == 9)
        #expect(entry.caption == "Chaise Longue twice")
        #expect(entry.status == .attended)
        #expect(entry.event?.headliner?.name == "Wet Leg")
        #expect(entry.event?.venue?.name == "O2 Academy Brixton")
        #expect(entry.rowVersion == 0, "new attributes take their defaults")
        #expect(entry.event?.statusRaw == "scheduled")

        let pending = try ctx.fetch(FetchDescriptor<PendingMutation>())
        #expect(pending.count == 1, "the unsynced Stage 1 edit survives")
        #expect(pending.first?.mutation == .upsertEntry(legacyRow), "and still decodes")
        #expect(pending.first?.dirtyFields == ["*"], "it keeps the whole entry dirty until it's sent")
        #expect(try ctx.fetchCount(FetchDescriptor<CachedSetlist>()) == 1)
        #expect(SyncMerge.cursor(in: ctx) == 0, "the first v2 sync is a full pull")

        ctx.backfillEntryEventIDs()
        #expect(entry.eventID == eventID)
        #expect(ctx.entry(forEventID: eventID)?.id == entryID)
    }

    @Test func anUnversionedStage1StoreMigrates() throws {
        let url = try tempStore()
        try writeStage1Store(at: url, versioned: false)
        try assertMigrated(url)
    }

    @Test func aV1StoreMigrates() throws {
        let url = try tempStore()
        try writeStage1Store(at: url, versioned: true)
        try assertMigrated(url)
    }

    /// Wave B stores (V2) gain the Find my shows tables (V3) and keep everything else.
    @Test func aV2StoreMigratesToV3() throws {
        let url = try tempStore()
        do {
            let schema = Schema(versionedSchema: AftieSchemaV2.self)
            let v2 = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let ctx = ModelContext(v2)
            let venue = Venue(name: "O2 Academy Brixton", city: "London", isPrivate: false)
            let event = LiveEvent(id: eventID, type: .show, name: "Wet Leg", venue: venue, startsOn: ShowDay(iso: "2026-03-14")!,
                                  endsOn: nil, isPrivate: false)
            ctx.insert(venue)
            ctx.insert(event)
            ctx.insert(Entry(id: entryID, userID: user, event: event, status: .attended, rating: 9))
            ctx.insert(SyncCursor(since: 42))
            try ctx.save()
        }
        let container = try AftieSchema.container(url: url)
        let ctx = ModelContext(container)
        #expect(try ctx.fetch(FetchDescriptor<Entry>()).first?.rating == 9)
        #expect(SyncMerge.cursor(in: ctx) == 42, "the cursor survives: no full re-pull")
        ctx.insert(EntryPhoto(entryID: entryID, localIdentifier: "local-1", cloudIdentifier: "cloud-1", position: 0))
        ctx.insert(IngestDismissal(key: String(repeating: "a", count: 64)))
        try ctx.save()
        #expect(try ctx.fetchCount(FetchDescriptor<EntryPhoto>()) == 1)
        #expect(try ctx.fetchCount(FetchDescriptor<IngestDismissal>()) == 1)
    }

    @Test func aMigratedOutboxRowSyncsAsAnInsert() async throws {
        let url = try tempStore()
        try writeStage1Store(at: url, versioned: false)
        let container = try AftieSchema.container(url: url)
        let ev = EventDTO(id: eventID, type: .show, name: "Wet Leg", startsOn: ShowDay(iso: "2026-03-14")!, endsOn: nil,
                          externalIDs: nil, createdBy: nil, venue: nil, lineup: nil)
        let backend = FakeBackend(seedEvents: [ev])
        let sync = SyncEngine(context: container.mainContext, backend: backend)
        await sync.sync()
        let pushed = await backend.pushed
        #expect(pushed == [.upsertEntry(legacyRow)])
        #expect(await backend.serverEntry(entryID)?.caption == "Chaise Longue twice")
        await sync.shutdown()
    }
}
