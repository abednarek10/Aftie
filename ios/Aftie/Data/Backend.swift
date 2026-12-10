import AftieCore
import AftieIngest
import Foundation

/// One unit of work for the server, persisted in the outbox (`PendingMutation`) until acknowledged.
///
/// Sync v2 (ARCHITECTURE §5.2): the outbox is sent as batches to `apply_mutations`. Case names and
/// payload shapes are persisted, so Stage 1 rows still decode after an update: never rename a case
/// or a label; add new ones instead.
enum Mutation: Codable, Sendable, Equatable {
    case upsertManualEvent(ManualEventBundle)
    case deleteManualEvent(eventID: UUID)
    /// The full row: `entry.insert`. Inserting an id that already exists patches every given field,
    /// and a second device's insert of the same show folds into the first. (Stage 1 sent this as a
    /// whole-row upsert; old outbox rows replay safely as inserts.)
    case upsertEntry(EntryRow)
    /// Only the changed columns: `entry.patch` (field-level merge across devices).
    case patchEntry(id: UUID, fields: EntryPatch)
    case deleteEntry(id: UUID)
    case updateProfile(ProfileRow)
    case track(AnalyticsRow)
    /// MetricKit crash/hang/launch data. Carries no user id (`client_diagnostics` has none).
    case diagnostic(DiagnosticRow)
    /// A photo kept with a show: its opaque `PHCloudIdentifier` only (DECISIONS D12, DATA_MODEL §5.4).
    case upsertEntryPhoto(EntryPhotoRow)

    var kind: String {
        switch self {
        case .upsertManualEvent: "upsertManualEvent"
        case .deleteManualEvent: "deleteManualEvent"
        case .upsertEntry: "upsertEntry"
        case .patchEntry: "patchEntry"
        case .deleteEntry: "deleteEntry"
        case .updateProfile: "updateProfile"
        case .track: "track"
        case .diagnostic: "diagnostic"
        case .upsertEntryPhoto: "upsertEntryPhoto"
        }
    }

    var entryID: UUID? {
        switch self {
        case let .upsertEntry(row): row.id
        case let .patchEntry(id, _): id
        case let .deleteEntry(id): id
        case let .upsertEntryPhoto(row): row.entryID
        default: nil
        }
    }

    /// See `PendingMutation.fieldsMask`. A photo is tied to its entry (removing the show drops it from
    /// the outbox) but dirties no entry column, so a pull still updates the show around it.
    var fieldsMask: String {
        switch self {
        case .upsertEntry, .deleteEntry: "*"
        case let .patchEntry(_, patch): patch.fields.map(\.rawValue).sorted().joined(separator: ",")
        case .upsertEntryPhoto: "photos"
        default: ""
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// The entry columns a client may patch (`apply_mutations` refuses any other key).
enum EntryField: String, Codable, Sendable, CaseIterable, Hashable {
    case status
    case rating
    case caption
    case isPrivate = "is_private"
    case setsSeen = "sets_seen"
    case eventID = "event_id"
}

/// A field-level patch. `fields` says which columns are sent; a listed field whose value is nil is
/// sent as an explicit null (clearing a rating), an unlisted one isn't sent at all.
struct EntryPatch: Codable, Sendable, Equatable {
    var fields: Set<EntryField>
    var status: EntryStatus?
    var rating: Int?
    var caption: String?
    var isPrivate: Bool?
    var setsSeen: [UUID]?
    var eventID: UUID?

    init(fields: Set<EntryField> = [], status: EntryStatus? = nil, rating: Int? = nil, caption: String? = nil,
         isPrivate: Bool? = nil, setsSeen: [UUID]? = nil, eventID: UUID? = nil) {
        self.fields = fields
        self.status = status
        self.rating = rating
        self.caption = caption
        self.isPrivate = isPrivate
        self.setsSeen = setsSeen
        self.eventID = eventID
    }

    /// The listed fields, valued from `row` (the entry's current state: latest value wins).
    init(fields: Set<EntryField>, from row: EntryRow) {
        self.init(fields: fields)
        for f in fields {
            switch f {
            case .status: status = row.status
            case .rating: rating = row.rating
            case .caption: caption = row.caption
            case .isPrivate: isPrivate = row.isPrivate
            case .setsSeen: setsSeen = row.setsSeen
            case .eventID: eventID = row.eventID
            }
        }
    }
}

/// One outbox row as it goes over the wire. `id` is the client mutation id (idempotency key).
struct OutboxItem: Sendable, Equatable {
    let id: UUID
    let mutation: Mutation
}

/// `apply_mutations` answers one of these per op, in batch order.
struct MutationResult: Decodable, Sendable, Equatable {
    enum Status: String, Decodable, Sendable { case ok, rejected, conflict }

    let id: UUID?
    let status: Status
    let code: String?
    let rowID: UUID?
    let rowVersion: Int64?
    let replayed: Bool?

    init(id: UUID?, status: Status, code: String? = nil, rowID: UUID? = nil, rowVersion: Int64? = nil, replayed: Bool? = nil) {
        self.id = id
        self.status = status
        self.code = code
        self.rowID = rowID
        self.rowVersion = rowVersion
        self.replayed = replayed
    }

    enum CodingKeys: String, CodingKey {
        case id, status, code, replayed
        case rowID = "row_id"
        case rowVersion = "row_version"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `id` echoes what was sent; a malformed one comes back as a string we can't parse.
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? nil
        status = try c.decode(Status.self, forKey: .status)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        rowID = (try? c.decodeIfPresent(UUID.self, forKey: .rowID)) ?? nil
        rowVersion = try c.decodeIfPresent(Int64.self, forKey: .rowVersion)
        replayed = try c.decodeIfPresent(Bool.self, forKey: .replayed)
    }

    var isGone: Bool { status == .conflict && code == "gone" }
}

enum BackendError: Error, Equatable {
    /// No connectivity / timeouts. Retry later, keep the mutation.
    case offline
    /// Server said no (RLS, constraint, bad data). Retrying won't help.
    case rejected(String)
    /// Anything else (5xx, decoding). Retry a few times.
    case transient(String)
    case notSignedIn
}

/// Everything the app needs from the server. `SupabaseBackend` is the real one;
/// tests, previews and UI tests use `FakeBackend`.
protocol Backend: Sendable {
    /// Sync v2 push: one `apply_mutations` call for up to `SyncEngine.batchLimit` ops.
    func apply(_ batch: [OutboxItem]) async throws -> [MutationResult]
    /// Sync v2 pull: one page of `pull_changes(since, lim)`.
    func pullChanges(since: Int64, limit: Int) async throws -> ChangeSet
    /// `POST events/search` with `v: 2`: setlist.fm + Ticketmaster merged, upcoming and past together.
    func search(_ query: String, mode: SearchMode) async throws -> SearchPage
    /// `POST events/resolve-url`: a pasted ticket link to candidate shows.
    func resolveURL(_ url: URL) async throws -> ResolveURLResult
    func setlist(eventID: UUID) async throws -> SetlistDTO
    /// `POST events/resolve`: at most 25 `(artist?, venue?, city?, venue_ext?, day)` tuples, one answer per
    /// tuple in order (nil where the server ran out of time). Used by Find my shows.
    func resolve(_ tuples: [ResolveTuple]) async throws -> [[CatalogMatch<CatalogEventDTO>]?]
}

extension Error {
    /// Classify transport failures. Anything URLSession reports as "no route" is offline.
    var isOfflineError: Bool {
        if let b = self as? BackendError { return b == .offline }
        let ns = self as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let offline: Set<Int> = [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
            NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
            NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive,
            NSURLErrorSecureConnectionFailed,
        ]
        return offline.contains(ns.code)
    }
}
