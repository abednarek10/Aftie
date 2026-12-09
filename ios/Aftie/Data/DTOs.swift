import AftieCore
import Foundation

// Wire types for Supabase (snake_case, matching Postgres columns exactly).

// MARK: - Reads

struct VenueDTO: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let city: String?
    let region: String?
    let country: String?
    let lat: Double?
    let lng: Double?
    let externalIDs: [String: String?]?
    let createdBy: UUID?

    enum CodingKeys: String, CodingKey {
        case id, name, city, region, country, lat, lng
        case externalIDs = "external_ids"
        case createdBy = "created_by"
    }
}

struct ArtistDTO: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let externalIDs: [String: String?]?
    let createdBy: UUID?

    enum CodingKeys: String, CodingKey {
        case id, name
        case externalIDs = "external_ids"
        case createdBy = "created_by"
    }
}

struct LineupDTO: Codable, Sendable, Equatable {
    let billingOrder: Int
    let artist: ArtistDTO?

    enum CodingKeys: String, CodingKey {
        case billingOrder = "billing_order"
        case artist
    }
}

struct EventDTO: Codable, Sendable, Equatable {
    let id: UUID
    let type: EventType
    let name: String
    let startsOn: ShowDay
    let endsOn: ShowDay?
    let externalIDs: [String: String?]?
    let createdBy: UUID?
    let venue: VenueDTO?
    let lineup: [LineupDTO]?

    enum CodingKeys: String, CodingKey {
        case id, type, name, venue
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case externalIDs = "external_ids"
        case createdBy = "created_by"
        case lineup = "event_artists"
    }
}

struct EntryDTO: Codable, Sendable, Equatable {
    let id: UUID
    let userID: UUID
    let status: EntryStatus
    let rating: Int?
    let caption: String?
    let setsSeen: [UUID]
    let isPrivate: Bool
    let createdAt: Date
    let updatedAt: Date
    let event: EventDTO

    enum CodingKeys: String, CodingKey {
        case id, status, rating, caption, event
        case userID = "user_id"
        case setsSeen = "sets_seen"
        case isPrivate = "is_private"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    /// PostgREST embed: entry → event → venue + lineup → artist.
    static let selectQuery = """
    id,user_id,status,rating,caption,sets_seen,is_private,created_at,updated_at,\
    event:events(id,type,name,starts_on,ends_on,external_ids,created_by,\
    venue:venues(id,name,city,region,country,lat,lng,external_ids,created_by),\
    event_artists(billing_order,artist:artists(id,name,external_ids,created_by)))
    """
}

// MARK: - Writes (outbox payloads)

struct EntryRow: Codable, Sendable, Equatable {
    let id: UUID
    let userID: UUID
    let eventID: UUID
    let status: EntryStatus
    let rating: Int?
    let caption: String?
    let setsSeen: [UUID]
    let isPrivate: Bool

    enum CodingKeys: String, CodingKey {
        case id, status, rating, caption
        case userID = "user_id"
        case eventID = "event_id"
        case setsSeen = "sets_seen"
        case isPrivate = "is_private"
    }

    // Explicit nulls so clearing a rating/caption actually clears it server-side
    // (synthesized Encodable would omit nil keys and PostgREST would keep the old value).
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userID, forKey: .userID)
        try c.encode(eventID, forKey: .eventID)
        try c.encode(status, forKey: .status)
        try c.encode(rating, forKey: .rating)
        try c.encode(caption, forKey: .caption)
        try c.encode(setsSeen, forKey: .setsSeen)
        try c.encode(isPrivate, forKey: .isPrivate)
    }
}

struct VenueRow: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let city: String?
    let createdBy: UUID

    enum CodingKeys: String, CodingKey {
        case id, name, city
        case createdBy = "created_by"
    }
}

struct ArtistRow: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let createdBy: UUID

    enum CodingKeys: String, CodingKey {
        case id, name
        case createdBy = "created_by"
    }
}

struct EventRow: Codable, Sendable, Equatable {
    let id: UUID
    let type: EventType
    let name: String
    let venueID: UUID?
    let startsOn: ShowDay
    let endsOn: ShowDay?
    let createdBy: UUID

    enum CodingKeys: String, CodingKey {
        case id, type, name
        case venueID = "venue_id"
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case createdBy = "created_by"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encode(name, forKey: .name)
        try c.encode(venueID, forKey: .venueID)
        try c.encode(startsOn, forKey: .startsOn)
        try c.encode(endsOn, forKey: .endsOn)
        try c.encode(createdBy, forKey: .createdBy)
    }
}

struct EventArtistRow: Codable, Sendable, Equatable {
    let eventID: UUID
    let artistID: UUID
    let billingOrder: Int

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case artistID = "artist_id"
        case billingOrder = "billing_order"
    }
}

/// Everything needed to create/replace a user's private (manually entered) event.
struct ManualEventBundle: Codable, Sendable, Equatable {
    let venue: VenueRow?
    let artist: ArtistRow
    let event: EventRow
}

struct ProfileRow: Codable, Sendable, Equatable {
    let id: UUID
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

struct AnalyticsRow: Codable, Sendable, Equatable {
    let userID: UUID
    let name: String
    let properties: [String: String]
    let occurredAt: Date

    enum CodingKeys: String, CodingKey {
        case name, properties
        case userID = "user_id"
        case occurredAt = "occurred_at"
    }
}

/// One row of `client_diagnostics`: MetricKit crash, hang, CPU, disk and daily launch data.
/// Deliberately no user id; values are shaped (see `DeviceInfo`) to pass the table's CHECKs.
struct DiagnosticRow: Codable, Sendable, Equatable {
    let appVersion: String
    let osVersion: String
    let deviceClass: String
    /// crash | hang | cpu | disk | launch | store_recovered
    let kind: String
    let signature: String?
    let payload: [String: String]

    enum CodingKeys: String, CodingKey {
        case kind, signature, payload
        case appVersion = "app_version"
        case osVersion = "os_version"
        case deviceClass = "device_class"
    }
}

// MARK: - Edge Function

enum SearchMode: String, Codable, Sendable {
    case upcoming, past, any
}

struct SearchRequest: Encodable, Sendable {
    let q: String
    let mode: SearchMode
}

struct SearchResultDTO: Codable, Sendable, Identifiable, Equatable {
    struct ArtistRef: Codable, Sendable, Equatable { let id: UUID; let name: String }
    struct VenueRef: Codable, Sendable, Equatable {
        let id: UUID
        let name: String
        let city: String?
        let region: String?
        let country: String?
    }

    let eventID: UUID
    let setlistfmID: String
    let type: EventType
    let name: String
    let startsOn: ShowDay
    let artist: ArtistRef
    let venue: VenueRef?
    let songCount: Int

    var id: UUID { eventID }

    enum CodingKeys: String, CodingKey {
        case type, name, artist, venue
        case eventID = "event_id"
        case setlistfmID = "setlistfm_id"
        case startsOn = "starts_on"
        case songCount = "song_count"
    }
}

struct SearchResponseDTO: Codable, Sendable {
    let results: [SearchResultDTO]
    let cached: Bool?
}

struct SetlistDTO: Codable, Sendable, Equatable {
    struct Song: Codable, Sendable, Equatable, Hashable {
        let name: String
        let info: String?
        let cover: String?
    }
    struct Segment: Codable, Sendable, Equatable {
        let name: String?
        let encore: Bool
        let songs: [Song]
    }
    let sets: [Segment]
    let url: String?
    let attribution: String?

    var isEmpty: Bool { sets.allSatisfy { $0.songs.isEmpty } }
}

extension Dictionary where Key == String, Value == String? {
    var compacted: [String: String] { compactMapValues { $0 } }
}
