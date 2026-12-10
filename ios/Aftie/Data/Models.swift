import AftieCore
import Foundation
import SwiftData

// Local mirror of the Postgres schema. SwiftData is the UI's source of truth;
// Supabase is the durable store. See SyncEngine for how they converge.
//
// Dates stored as ISO "yyyy-MM-dd" strings (like Postgres `date`) — they sort
// correctly as strings and never drift across time zones.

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
    /// true when this row was created by the user (manual entry) and is visible only to them.
    var isPrivate: Bool
    // V2
    var timezone: String?
    var rowVersion: Int64 = 0

    init(id: UUID = UUID(), name: String, city: String? = nil, region: String? = nil, country: String? = nil,
         lat: Double? = nil, lng: Double? = nil, externalIDs: [String: String] = [:], isPrivate: Bool) {
        self.id = id
        self.name = name
        self.city = city
        self.region = region
        self.country = country
        self.lat = lat
        self.lng = lng
        self.externalIDs = externalIDs
        self.isPrivate = isPrivate
    }

    /// "Manchester, United Kingdom" / "Brooklyn, NY"
    var place: String? {
        let bits = [city, region ?? country].compactMap { $0?.isEmpty == false ? $0 : nil }
        return bits.isEmpty ? nil : bits.joined(separator: ", ")
    }
}

@Model
final class Artist {
    @Attribute(.unique) var id: UUID
    var name: String
    var externalIDs: [String: String]
    var isPrivate: Bool
    // V2
    var rowVersion: Int64 = 0

    init(id: UUID = UUID(), name: String, externalIDs: [String: String] = [:], isPrivate: Bool) {
        self.id = id
        self.name = name
        self.externalIDs = externalIDs
        self.isPrivate = isPrivate
    }
}

@Model
final class LiveEvent {
    @Attribute(.unique) var id: UUID
    var typeRaw: String            // "show" | "festival"
    var name: String
    var venue: Venue?
    var startsOn: String           // yyyy-MM-dd
    var endsOn: String?
    var externalIDs: [String: String]
    var isPrivate: Bool
    @Relationship(deleteRule: .cascade, inverse: \LineupSlot.event)
    var lineup: [LineupSlot] = []
    // V2
    var startsAt: Date?
    var doorsAt: Date?
    var statusRaw: String = "scheduled"
    var ticketURL: String?
    var rowVersion: Int64 = 0
    /// Local only: when a remote search or resolve last returned this catalog show. It keeps the show in
    /// the on-device search index (ARCHITECTURE §2.3) and drives LRU eviction of unreferenced rows.
    var catalogSeenAt: Date?
    /// Local only: song count from the search result, for "23 songs" on result rows.
    var songCount: Int = 0

    init(id: UUID = UUID(), type: EventType, name: String, venue: Venue?, startsOn: ShowDay, endsOn: ShowDay?,
         externalIDs: [String: String] = [:], isPrivate: Bool) {
        self.id = id
        self.typeRaw = type.rawValue
        self.name = name
        self.venue = venue
        self.startsOn = startsOn.iso
        self.endsOn = endsOn?.iso
        self.externalIDs = externalIDs
        self.isPrivate = isPrivate
    }

    var type: EventType { EventType(rawValue: typeRaw) ?? .show }
    var start: ShowDay { ShowDay(iso: startsOn) ?? .today() }
    var end: ShowDay? { endsOn.flatMap(ShowDay.init(iso:)) }
    var headliner: Artist? { lineup.sorted { $0.billingOrder < $1.billingOrder }.first?.artist }
    var setlistFMID: String? { externalIDs["setlistfm"] }
}

enum EventType: String, Codable, CaseIterable, Sendable {
    case show
    case festival
}

@Model
final class LineupSlot {
    var event: LiveEvent?
    var artist: Artist?
    var billingOrder: Int

    init(event: LiveEvent? = nil, artist: Artist?, billingOrder: Int) {
        self.event = event
        self.artist = artist
        self.billingOrder = billingOrder
    }
}

/// The user's relationship to a show. This is "a SHOW" in product terms.
@Model
final class Entry {
    @Attribute(.unique) var id: UUID
    var userID: UUID
    var event: LiveEvent?
    var statusRaw: String          // "going" | "attended"
    var rating: Int?
    var caption: String?
    var setsSeen: [UUID]
    var isPrivate: Bool
    var createdAt: Date
    var updatedAt: Date
    /// Denormalized from event for fast @Query sorting (SwiftData can't sort across relationships reliably).
    var startsOn: String
    var endsOn: String?
    // V2
    /// Denormalised event id (ARCHITECTURE §2.2): lookups by event without a relationship predicate.
    var eventID: UUID?
    var rowVersion: Int64 = 0
    var addedViaRaw: String?

    init(id: UUID = UUID(), userID: UUID, event: LiveEvent, status: EntryStatus, rating: Int? = nil, caption: String? = nil,
         setsSeen: [UUID] = [], isPrivate: Bool = true, createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.userID = userID
        self.event = event
        self.statusRaw = status.rawValue
        self.rating = rating
        self.caption = caption
        self.setsSeen = setsSeen
        self.isPrivate = isPrivate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.startsOn = event.startsOn
        self.endsOn = event.endsOn
        self.eventID = event.id
    }

    var status: EntryStatus {
        get { EntryStatus(rawValue: statusRaw) ?? .going }
        set { statusRaw = newValue.rawValue }
    }

    var start: ShowDay { ShowDay(iso: startsOn) ?? .today() }
    var end: ShowDay? { endsOn.flatMap(ShowDay.init(iso:)) }
    var isRecapped: Bool { rating != nil || !(caption ?? "").isEmpty }

    func phase(today: ShowDay = .today()) -> ShowPhase {
        ShowLifecycle.phase(status: status, start: start, end: end, isRecapped: isRecapped, today: today)
    }

    /// Display title: festival name for festivals, otherwise headliner (falls back to event name).
    var title: String {
        guard let event else { return "Untitled show" }
        if event.type == .festival { return event.name }
        return event.headliner?.name ?? event.name
    }

    /// "Venue · City" for rows, or nil when there's no venue.
    var placeLine: String? {
        guard let venue = event?.venue else { return nil }
        return [venue.name, venue.city].compactMap { $0 }.joined(separator: " · ")
    }

    func syncDenormalizedDates() {
        startsOn = event?.startsOn ?? startsOn
        endsOn = event?.endsOn
        if let id = event?.id, eventID != id { eventID = id }
    }
}

/// One queued write to the server. Created in the same SwiftData save as the local change,
/// so a change is never visible locally without also being queued.
@Model
final class PendingMutation {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var kind: String
    /// Entry this mutation touches, so pulls don't clobber unsynced local edits.
    var entryID: UUID?
    var payload: Data
    var attempts: Int
    var lastError: String?
    // V2
    /// Which entry columns this mutation carries, comma-separated ("rating,caption"), or "*" for the
    /// whole row (insert, delete). A pull never overwrites a field with a pending local change.
    /// Empty on Stage 1 rows, which were whole-row upserts.
    var fieldsMask: String = ""
    /// Held back until then (a removal that can still be undone).
    var notBefore: Date?

    /// `id` doubles as the client mutation id: `apply_mutations` is idempotent on it.
    init(mutation: Mutation, createdAt: Date = .now, notBefore: Date? = nil) throws {
        self.id = UUID()
        self.createdAt = createdAt
        self.kind = mutation.kind
        self.entryID = mutation.entryID
        self.payload = try Mutation.encoder.encode(mutation)
        self.attempts = 0
        self.fieldsMask = mutation.fieldsMask
        self.notBefore = notBefore
    }

    var mutation: Mutation? { try? Mutation.decoder.decode(Mutation.self, from: payload) }

    func replace(with mutation: Mutation) throws {
        kind = mutation.kind
        entryID = mutation.entryID
        payload = try Mutation.encoder.encode(mutation)
        fieldsMask = mutation.fieldsMask
    }

    /// Entry fields this row keeps dirty: nil when it touches no entry, `["*"]` for the whole row.
    var dirtyFields: Set<String>? {
        guard entryID != nil else { return nil }
        if fieldsMask.isEmpty || fieldsMask == "*" { return ["*"] }
        return Set(fieldsMask.split(separator: ",").map(String.init))
    }
}

/// Where incremental sync resumes (`pull_changes(since:)`). One row; local only.
@Model
final class SyncCursor {
    @Attribute(.unique) var key: String
    var since: Int64

    init(key: String = SyncCursor.main, since: Int64 = 0) {
        self.key = key
        self.since = since
    }

    static let main = "main"
}

/// Setlists are fetched once and kept for offline viewing.
@Model
final class CachedSetlist {
    @Attribute(.unique) var eventID: UUID
    var payload: Data
    var fetchedAt: Date

    init(eventID: UUID, payload: Data, fetchedAt: Date = .now) {
        self.eventID = eventID
        self.payload = payload
        self.fetchedAt = fetchedAt
    }
}


/// A photo kept with a show (V3). `localIdentifier` is the device's `PHAsset` id and never leaves the
/// phone; `cloudIdentifier` is Apple's opaque `PHCloudIdentifier` string, the only photo value that
/// syncs (DECISIONS D12), so the photos re-attach on a new iPhone on the same iCloud library.
/// Linked by `entryID` rather than a relationship, so `Entry` (and its schema hash) is unchanged.
@Model
final class EntryPhoto {
    @Attribute(.unique) var id: UUID
    var entryID: UUID
    var localIdentifier: String
    var cloudIdentifier: String?
    var position: Int
    var createdAt: Date

    init(id: UUID = UUID(), entryID: UUID, localIdentifier: String, cloudIdentifier: String?, position: Int, createdAt: Date = .now) {
        self.id = id
        self.entryID = entryID
        self.localIdentifier = localIdentifier
        self.cloudIdentifier = cloudIdentifier
        self.position = position
        self.createdAt = createdAt
    }
}

/// "Not a show" (V3, local only, never synced): a SHA-256 of the night's key, so a dismissed
/// suggestion never comes back and the ledger itself says nothing readable (DATA_MODEL §9).
@Model
final class IngestDismissal {
    @Attribute(.unique) var key: String
    var createdAt: Date

    init(key: String, createdAt: Date = .now) {
        self.key = key
        self.createdAt = createdAt
    }
}
