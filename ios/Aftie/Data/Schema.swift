import Foundation
import SwiftData

// SwiftData schema versions (ARCHITECTURE §5.5, DATA_MODEL §18).
//
// V1 is the Stage 1 store exactly as it shipped (it was opened unversioned, from the same model list).
// Its classes below are frozen copies: never edit them, or existing stores stop matching and can't
// migrate. V2 is the current model set in Models.swift. Every new stored attribute in V2 is optional
// or has a default, so V1 -> V2 is a lightweight migration: rows, the outbox and cached setlists survive.
//
// To change an existing model: copy the current classes into the latest schema enum here as frozen
// copies, make the change in Models.swift, add the next schema version and a stage, and extend
// `MigrationTests`. Adding a new model only needs a new version listing it (V3 did that).

enum AftieSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [LocalProfile.self, Venue.self, Artist.self, LiveEvent.self, LineupSlot.self, Entry.self, PendingMutation.self,
         CachedSetlist.self]
    }

    @Model
    final class LocalProfile {
        @Attribute(.unique) var id: UUID
        var displayName: String?

        init(id: UUID, displayName: String?) {
            self.id = id
            self.displayName = displayName
        }
    }

    @Model
    final class Venue {
        @Attribute(.unique) var id: UUID
        var name: String
        var city: String?
        var region: String?
        var country: String?
        var lat: Double?
        var lng: Double?
        var externalIDs: [String: String]
        var isPrivate: Bool

        init(id: UUID, name: String, city: String?, isPrivate: Bool) {
            self.id = id
            self.name = name
            self.city = city
            self.externalIDs = [:]
            self.isPrivate = isPrivate
        }
    }

    @Model
    final class Artist {
        @Attribute(.unique) var id: UUID
        var name: String
        var externalIDs: [String: String]
        var isPrivate: Bool

        init(id: UUID, name: String, isPrivate: Bool) {
            self.id = id
            self.name = name
            self.externalIDs = [:]
            self.isPrivate = isPrivate
        }
    }

    @Model
    final class LiveEvent {
        @Attribute(.unique) var id: UUID
        var typeRaw: String
        var name: String
        var venue: Venue?
        var startsOn: String
        var endsOn: String?
        var externalIDs: [String: String]
        var isPrivate: Bool
        @Relationship(deleteRule: .cascade, inverse: \LineupSlot.event)
        var lineup: [LineupSlot] = []

        init(id: UUID, typeRaw: String, name: String, venue: Venue?, startsOn: String, isPrivate: Bool) {
            self.id = id
            self.typeRaw = typeRaw
            self.name = name
            self.venue = venue
            self.startsOn = startsOn
            self.externalIDs = [:]
            self.isPrivate = isPrivate
        }
    }

    @Model
    final class LineupSlot {
        var event: LiveEvent?
        var artist: Artist?
        var billingOrder: Int

        init(event: LiveEvent?, artist: Artist?, billingOrder: Int) {
            self.event = event
            self.artist = artist
            self.billingOrder = billingOrder
        }
    }

    @Model
    final class Entry {
        @Attribute(.unique) var id: UUID
        var userID: UUID
        var event: LiveEvent?
        var statusRaw: String
        var rating: Int?
        var caption: String?
        var setsSeen: [UUID]
        var isPrivate: Bool
        var createdAt: Date
        var updatedAt: Date
        var startsOn: String
        var endsOn: String?

        init(id: UUID, userID: UUID, event: LiveEvent, statusRaw: String, rating: Int?, caption: String?) {
            self.id = id
            self.userID = userID
            self.event = event
            self.statusRaw = statusRaw
            self.rating = rating
            self.caption = caption
            self.setsSeen = []
            self.isPrivate = true
            self.createdAt = .now
            self.updatedAt = .now
            self.startsOn = event.startsOn
            self.endsOn = nil
        }
    }

    @Model
    final class PendingMutation {
        @Attribute(.unique) var id: UUID
        var createdAt: Date
        var kind: String
        var entryID: UUID?
        var payload: Data
        var attempts: Int
        var lastError: String?

        init(id: UUID, createdAt: Date, kind: String, entryID: UUID?, payload: Data) {
            self.id = id
            self.createdAt = createdAt
            self.kind = kind
            self.entryID = entryID
            self.payload = payload
            self.attempts = 0
        }
    }

    @Model
    final class CachedSetlist {
        @Attribute(.unique) var eventID: UUID
        var payload: Data
        var fetchedAt: Date

        init(eventID: UUID, payload: Data, fetchedAt: Date) {
            self.eventID = eventID
            self.payload = payload
            self.fetchedAt = fetchedAt
        }
    }
}

/// Sync v2 (row versions, the cursor, per-field dirty masks), the catalog-seen stamp for local
/// search, and the denormalised `Entry.eventID`. The classes are the live ones in Models.swift, and
/// none of them changed in V3, so V2 can keep naming them.
enum AftieSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [LocalProfile.self, Venue.self, Artist.self, LiveEvent.self, LineupSlot.self, Entry.self, PendingMutation.self,
         CachedSetlist.self, SyncCursor.self]
    }
}

/// Find my shows: photos kept with a show (`EntryPhoto`) and the "Not a show" ledger
/// (`IngestDismissal`). Two new entities, no change to the V2 ones: a lightweight migration.
enum AftieSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)

    static var models: [any PersistentModel.Type] {
        AftieSchemaV2.models + [EntryPhoto.self, IngestDismissal.self]
    }
}

enum AftieMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [AftieSchemaV1.self, AftieSchemaV2.self, AftieSchemaV3.self] }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: AftieSchemaV1.self, toVersion: AftieSchemaV2.self),
         .lightweight(fromVersion: AftieSchemaV2.self, toVersion: AftieSchemaV3.self)]
    }
}

enum AftieSchema {
    static var models: [any PersistentModel.Type] { AftieSchemaV3.models }

    static var schema: Schema { Schema(versionedSchema: AftieSchemaV3.self) }

    /// The app's store. `url` nil means SwiftData's default location (where Stage 1 stores live).
    static func container(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration(schema: schema, url: url)
        } else {
            config = ModelConfiguration(schema: schema)
        }
        return try ModelContainer(for: schema, migrationPlan: AftieMigrationPlan.self, configurations: config)
    }

    /// Opens the on-disk store. If it can't be opened (corrupt, or a migration failed), the file is
    /// moved aside rather than thrown away and a fresh store opens; the next sync is a full pull
    /// (the cursor starts at 0 in a new store), so the server copy comes back. Only an in-memory
    /// store as the very last resort. ARCHITECTURE §5.5.
    static func openRecovering(fileManager: FileManager = .default) -> (container: ModelContainer, recovered: Bool) {
        do {
            return (try container(), false)
        } catch {
            let url = ModelConfiguration(schema: schema).url
            let stamp = Int(Date.now.timeIntervalSince1970)
            for suffix in ["", "-wal", "-shm"] {
                let from = URL(fileURLWithPath: url.path + suffix)
                guard fileManager.fileExists(atPath: from.path) else { continue }
                let to = URL(fileURLWithPath: url.path + ".corrupt-\(stamp)" + suffix)
                try? fileManager.moveItem(at: from, to: to)
            }
            if let fresh = try? container() { return (fresh, true) }
            // swiftlint:disable:next force_try
            return (try! container(inMemory: true), true)
        }
    }
}
