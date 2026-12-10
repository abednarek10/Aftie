import AftieCore
import AftieIngest
import Foundation

// Sync v2 and search v2 wire shapes. Contracts: supabase/migrations/20261209000000_sync_v2.sql
// (apply_mutations, pull_changes) and supabase/functions/events/index.ts (/search v2, /resolve-url).

// MARK: - JSON

/// Any JSON value, for building `apply_mutations` batches and reading lenient columns.
enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(b): try c.encode(b)
        case let .int(i): try c.encode(i)
        case let .double(d): try c.encode(d)
        case let .string(s): try c.encode(s)
        case let .array(a): try c.encode(a)
        case let .object(o): try c.encode(o)
        }
    }

    /// Any Encodable, as JSON (dates as ISO 8601).
    static func encoding<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try Mutation.encoder.encode(value)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    subscript(key: String) -> JSONValue? {
        if case let .object(o) = self { return o[key] }
        return nil
    }

    var stringValue: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case let .object(o) = self { return o }
        return nil
    }
}

extension Optional where Wrapped == String {
    var json: JSONValue { map(JSONValue.string) ?? .null }
}

extension Optional where Wrapped == Int {
    var json: JSONValue { map { JSONValue.int(Int64($0)) } ?? .null }
}

// MARK: - Dates

/// Postgres `to_jsonb(timestamptz)` gives "2026-12-09T10:11:12.123456+00:00"; PostgREST and the Edge
/// Function give "…Z" with or without fractions. Parse them all without trusting a formatter's
/// fractional-digit limits.
enum WireDates {
    // ISO8601DateFormatter is documented thread-safe.
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 11, s[s.index(s.startIndex, offsetBy: 10)] == " " {  // "2026-12-09 10:11:12+00"
            s.replaceSubrange(s.index(s.startIndex, offsetBy: 10)...s.index(s.startIndex, offsetBy: 10), with: "T")
        }
        var fraction = 0.0
        if let dot = s.firstIndex(of: "."), dot > s.startIndex {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isASCII, s[end].isNumber { end = s.index(after: end) }
            fraction = Double("0" + String(s[dot..<end])) ?? 0
            s.removeSubrange(dot..<end)
        }
        // "+00" (no minutes) -> "+00:00"
        if let sign = s.lastIndex(where: { $0 == "+" || $0 == "-" }), sign > s.index(s.startIndex, offsetBy: 10) {
            let tz = s[s.index(after: sign)...]
            if tz.count == 2 { s += ":00" } else if tz.count == 4, !tz.contains(":") {
                s.insert(":", at: s.index(sign, offsetBy: 3))
            }
        }
        guard let base = formatter.date(from: s) else { return nil }
        return base.addingTimeInterval(fraction)
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = WireDates.parse(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "unreadable date")
            }
            return date
        }
        return d
    }()
}

extension KeyedDecodingContainer {
    /// `external_ids` jsonb: keep string values, ignore anything else rather than failing a whole page.
    func lenientIDs(forKey key: Key) -> [String: String] {
        guard let raw = (try? decodeIfPresent([String: JSONValue].self, forKey: key)) ?? nil else { return [:] }
        return raw.compactMapValues(\.stringValue)
    }
}

// MARK: - Push

/// `{id, op, data}` for `apply_mutations`, per the op table in the sync_v2 migration.
enum WireMutation {
    static func op(_ m: Mutation) -> String {
        switch m {
        case .upsertManualEvent: "manual_event.upsert"
        case .deleteManualEvent: "manual_event.delete"
        case .upsertEntry: "entry.insert"
        case .patchEntry: "entry.patch"
        case .deleteEntry: "entry.delete"
        case .updateProfile: "profile.patch"
        case .track: "analytics.track"
        case .diagnostic: "diagnostic.report"
        case .upsertEntryPhoto: "entry_photo.upsert"
        }
    }

    static func data(_ m: Mutation) throws -> JSONValue {
        switch m {
        case let .upsertManualEvent(bundle):
            return try .encoding(bundle)
        case let .deleteManualEvent(eventID):
            return .object(["event_id": .string(eventID.uuidString)])
        case let .upsertEntry(row):
            return try .encoding(row)
        case let .patchEntry(id, patch):
            return .object(["id": .string(id.uuidString), "fields": .object(try fields(patch))])
        case let .deleteEntry(id):
            return .object(["id": .string(id.uuidString)])
        case let .updateProfile(row):
            return .object(["fields": .object(["display_name": row.displayName.json])])
        case let .track(row):
            return try .encoding(row)
        case let .diagnostic(row):
            return try .encoding(row)
        case let .upsertEntryPhoto(row):
            return try .encoding(row)
        }
    }

    /// Only the listed fields, with explicit nulls for cleared values.
    static func fields(_ p: EntryPatch) throws -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for f in p.fields {
            switch f {
            case .status: out[f.rawValue] = p.status.map { .string($0.rawValue) } ?? .null
            case .rating: out[f.rawValue] = p.rating.json
            case .caption: out[f.rawValue] = p.caption.json
            case .isPrivate: out[f.rawValue] = p.isPrivate.map(JSONValue.bool) ?? .null
            case .setsSeen: out[f.rawValue] = .array((p.setsSeen ?? []).map { .string($0.uuidString) })
            case .eventID: out[f.rawValue] = p.eventID.map { .string($0.uuidString) } ?? .null
            }
        }
        return out
    }

    static func encode(_ item: OutboxItem) throws -> JSONValue {
        .object(["id": .string(item.id.uuidString), "op": .string(op(item.mutation)), "data": try data(item.mutation)])
    }
}

struct ApplyMutationsParams: Encodable, Sendable {
    let batch: [JSONValue]
}

struct ApplyMutationsResponse: Decodable, Sendable {
    let results: [MutationResult]
}

struct PullChangesParams: Encodable, Sendable {
    let since: Int64
    let lim: Int
}

// MARK: - Pull

/// One page of `pull_changes`. Rows arrive as plain table rows (`to_jsonb`), events carry their lineup
/// as artist ids; everything an entry in the page needs to render is in the same page.
struct ChangeSet: Decodable, Sendable, Equatable {
    struct EntryChange: Decodable, Sendable, Equatable {
        let id: UUID
        let userID: UUID
        let eventID: UUID
        let status: EntryStatus
        let rating: Int?
        let caption: String?
        let setsSeen: [UUID]
        let isPrivate: Bool
        let createdAt: Date?
        let updatedAt: Date?
        let addedVia: String?
        let rowVersion: Int64

        init(id: UUID, userID: UUID, eventID: UUID, status: EntryStatus, rating: Int?, caption: String?, setsSeen: [UUID] = [],
             isPrivate: Bool = true, createdAt: Date? = nil, updatedAt: Date? = nil, addedVia: String? = nil, rowVersion: Int64) {
            self.id = id
            self.userID = userID
            self.eventID = eventID
            self.status = status
            self.rating = rating
            self.caption = caption
            self.setsSeen = setsSeen
            self.isPrivate = isPrivate
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.addedVia = addedVia
            self.rowVersion = rowVersion
        }

        enum CodingKeys: String, CodingKey {
            case id, status, rating, caption
            case userID = "user_id"
            case eventID = "event_id"
            case setsSeen = "sets_seen"
            case isPrivate = "is_private"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case addedVia = "added_via"
            case rowVersion = "row_version"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            userID = try c.decode(UUID.self, forKey: .userID)
            eventID = try c.decode(UUID.self, forKey: .eventID)
            status = (try? c.decode(EntryStatus.self, forKey: .status)) ?? .going
            rating = try c.decodeIfPresent(Int.self, forKey: .rating)
            caption = try c.decodeIfPresent(String.self, forKey: .caption)
            setsSeen = (try? c.decodeIfPresent([UUID].self, forKey: .setsSeen)) ?? []
            isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? true
            createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
            updatedAt = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
            addedVia = try? c.decodeIfPresent(String.self, forKey: .addedVia)
            rowVersion = (try? c.decodeIfPresent(Int64.self, forKey: .rowVersion)) ?? 0
        }
    }

    struct EventChange: Decodable, Sendable, Equatable {
        struct Slot: Decodable, Sendable, Equatable {
            let artistID: UUID
            let billingOrder: Int
            enum CodingKeys: String, CodingKey {
                case artistID = "artist_id"
                case billingOrder = "billing_order"
            }
        }

        let id: UUID
        let type: EventType
        let name: String
        let venueID: UUID?
        let startsOn: ShowDay
        let endsOn: ShowDay?
        let externalIDs: [String: String]
        let createdBy: UUID?
        let startsAt: Date?
        let doorsAt: Date?
        let status: String
        let ticketURL: String?
        let rowVersion: Int64
        let lineup: [Slot]?

        init(id: UUID, type: EventType, name: String, venueID: UUID?, startsOn: ShowDay, endsOn: ShowDay?,
             externalIDs: [String: String] = [:], createdBy: UUID?, startsAt: Date? = nil, doorsAt: Date? = nil,
             status: String = "scheduled", ticketURL: String? = nil, rowVersion: Int64 = 0, lineup: [Slot]?) {
            self.id = id
            self.type = type
            self.name = name
            self.venueID = venueID
            self.startsOn = startsOn
            self.endsOn = endsOn
            self.externalIDs = externalIDs
            self.createdBy = createdBy
            self.startsAt = startsAt
            self.doorsAt = doorsAt
            self.status = status
            self.ticketURL = ticketURL
            self.rowVersion = rowVersion
            self.lineup = lineup
        }

        enum CodingKeys: String, CodingKey {
            case id, type, name, status, lineup
            case venueID = "venue_id"
            case startsOn = "starts_on"
            case endsOn = "ends_on"
            case externalIDs = "external_ids"
            case createdBy = "created_by"
            case startsAt = "starts_at"
            case doorsAt = "doors_at"
            case ticketURL = "ticket_url"
            case rowVersion = "row_version"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            type = (try? c.decode(EventType.self, forKey: .type)) ?? .show
            name = try c.decode(String.self, forKey: .name)
            venueID = try c.decodeIfPresent(UUID.self, forKey: .venueID)
            startsOn = try c.decode(ShowDay.self, forKey: .startsOn)
            endsOn = try c.decodeIfPresent(ShowDay.self, forKey: .endsOn)
            externalIDs = c.lenientIDs(forKey: .externalIDs)
            createdBy = try c.decodeIfPresent(UUID.self, forKey: .createdBy)
            startsAt = try? c.decodeIfPresent(Date.self, forKey: .startsAt)
            doorsAt = try? c.decodeIfPresent(Date.self, forKey: .doorsAt)
            status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "scheduled"
            ticketURL = try? c.decodeIfPresent(String.self, forKey: .ticketURL)
            rowVersion = (try? c.decodeIfPresent(Int64.self, forKey: .rowVersion)) ?? 0
            lineup = try c.decodeIfPresent([Slot].self, forKey: .lineup)
        }
    }

    struct VenueChange: Decodable, Sendable, Equatable {
        let id: UUID
        let name: String
        let city: String?
        let region: String?
        let country: String?
        let lat: Double?
        let lng: Double?
        let externalIDs: [String: String]
        let createdBy: UUID?
        let timezone: String?
        let rowVersion: Int64

        init(id: UUID, name: String, city: String?, region: String? = nil, country: String? = nil, lat: Double? = nil,
             lng: Double? = nil, externalIDs: [String: String] = [:], createdBy: UUID?, timezone: String? = nil, rowVersion: Int64 = 0) {
            self.id = id
            self.name = name
            self.city = city
            self.region = region
            self.country = country
            self.lat = lat
            self.lng = lng
            self.externalIDs = externalIDs
            self.createdBy = createdBy
            self.timezone = timezone
            self.rowVersion = rowVersion
        }

        enum CodingKeys: String, CodingKey {
            case id, name, city, region, country, lat, lng, timezone
            case externalIDs = "external_ids"
            case createdBy = "created_by"
            case rowVersion = "row_version"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            city = try c.decodeIfPresent(String.self, forKey: .city)
            region = try c.decodeIfPresent(String.self, forKey: .region)
            country = try c.decodeIfPresent(String.self, forKey: .country)
            lat = try? c.decodeIfPresent(Double.self, forKey: .lat)
            lng = try? c.decodeIfPresent(Double.self, forKey: .lng)
            externalIDs = c.lenientIDs(forKey: .externalIDs)
            createdBy = try c.decodeIfPresent(UUID.self, forKey: .createdBy)
            timezone = try? c.decodeIfPresent(String.self, forKey: .timezone)
            rowVersion = (try? c.decodeIfPresent(Int64.self, forKey: .rowVersion)) ?? 0
        }
    }

    struct ArtistChange: Decodable, Sendable, Equatable {
        let id: UUID
        let name: String
        let externalIDs: [String: String]
        let createdBy: UUID?
        let rowVersion: Int64

        init(id: UUID, name: String, externalIDs: [String: String] = [:], createdBy: UUID?, rowVersion: Int64 = 0) {
            self.id = id
            self.name = name
            self.externalIDs = externalIDs
            self.createdBy = createdBy
            self.rowVersion = rowVersion
        }

        enum CodingKeys: String, CodingKey {
            case id, name
            case externalIDs = "external_ids"
            case createdBy = "created_by"
            case rowVersion = "row_version"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            externalIDs = c.lenientIDs(forKey: .externalIDs)
            createdBy = try c.decodeIfPresent(UUID.self, forKey: .createdBy)
            rowVersion = (try? c.decodeIfPresent(Int64.self, forKey: .rowVersion)) ?? 0
        }
    }

    struct Tombstone: Decodable, Sendable, Equatable {
        let entity: String
        let rowID: UUID
        let rowVersion: Int64

        init(entity: String, rowID: UUID, rowVersion: Int64) {
            self.entity = entity
            self.rowID = rowID
            self.rowVersion = rowVersion
        }

        enum CodingKeys: String, CodingKey {
            case entity
            case rowID = "row_id"
            case rowVersion = "row_version"
        }
    }

    var entries: [EntryChange]
    var events: [EventChange]
    var venues: [VenueChange]
    var artists: [ArtistChange]
    var tombstones: [Tombstone]
    var next: Int64
    var more: Bool
    var resync: Bool

    init(entries: [EntryChange] = [], events: [EventChange] = [], venues: [VenueChange] = [], artists: [ArtistChange] = [],
         tombstones: [Tombstone] = [], next: Int64 = 0, more: Bool = false, resync: Bool = false) {
        self.entries = entries
        self.events = events
        self.venues = venues
        self.artists = artists
        self.tombstones = tombstones
        self.next = next
        self.more = more
        self.resync = resync
    }

    enum CodingKeys: String, CodingKey {
        case entries, events, venues, artists, tombstones, next, more, resync
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decodeIfPresent([EntryChange].self, forKey: .entries) ?? []
        events = try c.decodeIfPresent([EventChange].self, forKey: .events) ?? []
        venues = try c.decodeIfPresent([VenueChange].self, forKey: .venues) ?? []
        artists = try c.decodeIfPresent([ArtistChange].self, forKey: .artists) ?? []
        tombstones = try c.decodeIfPresent([Tombstone].self, forKey: .tombstones) ?? []
        next = try c.decodeIfPresent(Int64.self, forKey: .next) ?? 0
        more = try c.decodeIfPresent(Bool.self, forKey: .more) ?? false
        resync = try c.decodeIfPresent(Bool.self, forKey: .resync) ?? false
    }

    /// Rows touched by this page: the merge goes off the main actor above a threshold.
    var rowCount: Int { entries.count + events.count + venues.count + artists.count + tombstones.count }

    /// A Stage 1 style full pull (entries with embedded events) as a change set.
    init(fullPull dtos: [EntryDTO]) {
        self.init()
        var seenEvents = Set<UUID>(), seenVenues = Set<UUID>(), seenArtists = Set<UUID>()
        for dto in dtos {
            let e = dto.event
            if let v = e.venue, seenVenues.insert(v.id).inserted {
                venues.append(VenueChange(id: v.id, name: v.name, city: v.city, region: v.region, country: v.country, lat: v.lat,
                                          lng: v.lng, externalIDs: v.externalIDs?.compacted ?? [:], createdBy: v.createdBy))
            }
            var slots: [EventChange.Slot] = []
            for slot in e.lineup ?? [] {
                guard let a = slot.artist else { continue }
                if seenArtists.insert(a.id).inserted {
                    artists.append(ArtistChange(id: a.id, name: a.name, externalIDs: a.externalIDs?.compacted ?? [:], createdBy: a.createdBy))
                }
                slots.append(EventChange.Slot(artistID: a.id, billingOrder: slot.billingOrder))
            }
            if seenEvents.insert(e.id).inserted {
                events.append(EventChange(id: e.id, type: e.type, name: e.name, venueID: e.venue?.id, startsOn: e.startsOn,
                                          endsOn: e.endsOn, externalIDs: e.externalIDs?.compacted ?? [:], createdBy: e.createdBy,
                                          lineup: slots))
            }
            entries.append(EntryChange(id: dto.id, userID: dto.userID, eventID: e.id, status: dto.status, rating: dto.rating,
                                       caption: dto.caption, setsSeen: dto.setsSeen, isPrivate: dto.isPrivate,
                                       createdAt: dto.createdAt, updatedAt: dto.updatedAt, rowVersion: 0))
        }
    }
}

// MARK: - Search v2 and links

/// `CatalogEventDTO` (ARCHITECTURE §4.1): a superset of the Stage 1 search result. Ticketmaster rows
/// may have no setlist.fm id; `image_url` is never stored or rendered by default.
struct CatalogEventDTO: Codable, Sendable, Identifiable, Equatable {
    struct ArtistRef: Codable, Sendable, Equatable {
        let id: UUID
        let name: String
    }

    struct VenueRef: Codable, Sendable, Equatable {
        let id: UUID
        let name: String
        let city: String?
        let region: String?
        let country: String?
        var timezone: String?
    }

    struct LineupRef: Codable, Sendable, Equatable {
        let id: UUID
        let name: String
        let billingOrder: Int

        enum CodingKeys: String, CodingKey {
            case id, name
            case billingOrder = "billing_order"
        }
    }

    let eventID: UUID
    let setlistfmID: String?
    var ticketmasterID: String?
    let type: EventType
    let name: String
    let startsOn: ShowDay
    var endsOn: ShowDay?
    var startsAt: Date?
    var doorsAt: Date?
    var status: String?
    let artist: ArtistRef?
    var lineup: [LineupRef]?
    let venue: VenueRef?
    var ticketURL: String?
    let songCount: Int

    var id: UUID { eventID }

    enum CodingKeys: String, CodingKey {
        case type, name, artist, venue, lineup, status
        case eventID = "event_id"
        case setlistfmID = "setlistfm_id"
        case ticketmasterID = "ticketmaster_id"
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case startsAt = "starts_at"
        case doorsAt = "doors_at"
        case ticketURL = "ticket_url"
        case songCount = "song_count"
    }

    /// Headliner for shows, the name for festivals.
    var title: String {
        if type == .festival { return name }
        return artist?.name ?? name
    }

    var lastDay: ShowDay { endsOn ?? startsOn }
}

extension CatalogEventDTO {
    /// The Stage 1 search result's shape (setlist.fm rows), kept for callers and tests that build one.
    init(eventID: UUID, setlistfmID: String?, type: EventType, name: String, startsOn: ShowDay, artist: ArtistRef,
         venue: VenueRef?, songCount: Int) {
        self.init(eventID: eventID, setlistfmID: setlistfmID, ticketmasterID: nil, type: type, name: name, startsOn: startsOn,
                  endsOn: nil, startsAt: nil, doorsAt: nil, status: nil, artist: artist, lineup: nil, venue: venue,
                  ticketURL: nil, songCount: songCount)
    }
}

/// Stage 1 name for a search result; every Stage 1 field keeps its name in `CatalogEventDTO`.
typealias SearchResultDTO = CatalogEventDTO

struct SearchPage: Decodable, Sendable, Equatable {
    var results: [CatalogEventDTO]
    /// A source missed the server's soft deadline; asking again shortly gets the rest from its cache.
    var partial: Bool

    init(results: [CatalogEventDTO], partial: Bool = false) {
        self.results = results
        self.partial = partial
    }

    enum CodingKeys: String, CodingKey { case results, partial }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = try c.decodeIfPresent([CatalogEventDTO].self, forKey: .results) ?? []
        partial = try c.decodeIfPresent(Bool.self, forKey: .partial) ?? false
    }
}

struct SearchRequestV2: Encodable, Sendable {
    let q: String
    let mode: SearchMode
    let v = 2

    enum CodingKeys: String, CodingKey { case q, mode, v }
}

struct ResolveURLRequest: Encodable, Sendable {
    let url: String
}

/// `/resolve-url`: `resolved` (one exact match), `candidates` (scored), or `unresolved` (reason).
struct ResolveURLResult: Decodable, Sendable, Equatable {
    struct Facts: Decodable, Sendable, Equatable {
        let artist: String?
        let venue: String?
        let city: String?
        let day: String?
    }

    struct Match: Decodable, Sendable, Equatable {
        let event: CatalogEventDTO
    }

    let status: String
    let candidate: Facts?
    let matches: [Match]
    let reason: String?

    init(status: String, candidate: Facts? = nil, matches: [Match] = [], reason: String? = nil) {
        self.status = status
        self.candidate = candidate
        self.matches = matches
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey { case status, candidate, matches, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(String.self, forKey: .status)
        candidate = try? c.decodeIfPresent(Facts.self, forKey: .candidate)
        matches = (try? c.decodeIfPresent([Match].self, forKey: .matches)) ?? []
        reason = try? c.decodeIfPresent(String.self, forKey: .reason)
    }

    var events: [CatalogEventDTO] { matches.map(\.event) }
}

// MARK: - /resolve (Find my shows)

struct ResolveRequest: Encodable, Sendable {
    let tuples: [ResolveTuple]
}

/// `{matches: [{kind, idx, candidates: [{event, artist_sim, venue_sim, date_sim}], error?}], partial}`.
struct ResolveResponse: Decodable, Sendable {
    struct Candidate: Decodable, Sendable {
        let event: CatalogEventDTO
        let artistSim: Double?
        let venueSim: Double?
        let dateSim: Double

        enum CodingKeys: String, CodingKey {
            case event
            case artistSim = "artist_sim"
            case venueSim = "venue_sim"
            case dateSim = "date_sim"
        }
    }

    struct Match: Decodable, Sendable {
        let kind: String
        let idx: Int
        let candidates: [Candidate]
        let error: String?

        enum CodingKeys: String, CodingKey { case kind, idx, candidates, error }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = try c.decode(String.self, forKey: .kind)
            idx = try c.decode(Int.self, forKey: .idx)
            // One odd row must not sink the batch.
            let raw = (try? c.decode([LenientCandidate].self, forKey: .candidates)) ?? []
            candidates = raw.compactMap(\.value)
            error = try c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    struct LenientCandidate: Decodable, Sendable {
        let value: Candidate?
        init(from decoder: Decoder) throws { value = try? Candidate(from: decoder) }
    }

    let matches: [Match]
    let partial: Bool

    enum CodingKeys: String, CodingKey { case matches, partial }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        matches = try c.decodeIfPresent([Match].self, forKey: .matches) ?? []
        partial = try c.decodeIfPresent(Bool.self, forKey: .partial) ?? false
    }

    /// One answer per tuple, in order. A tuple the server didn't answer, or answered with nothing while
    /// the response is `partial` (it ran out of time), is nil: "not looked up", not "nothing there".
    func answers(tupleCount: Int) -> [[CatalogMatch<CatalogEventDTO>]?] {
        var out = [[CatalogMatch<CatalogEventDTO>]?](repeating: nil, count: tupleCount)
        for m in matches where m.kind == "tuple" && m.idx >= 0 && m.idx < tupleCount && m.error == nil {
            if m.candidates.isEmpty && partial { continue }
            out[m.idx] = m.candidates.map {
                CatalogMatch(event: $0.event, eventKey: $0.event.eventID.uuidString, artistSim: $0.artistSim, venueSim: $0.venueSim,
                             dateSim: $0.dateSim)
            }
        }
        return out
    }
}
