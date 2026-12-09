import AftieCore
import Foundation

/// One unit of work for the server. Persisted in the outbox (PendingMutation) until acknowledged.
enum Mutation: Codable, Sendable, Equatable {
    case upsertManualEvent(ManualEventBundle)
    case deleteManualEvent(eventID: UUID)
    case upsertEntry(EntryRow)
    case deleteEntry(id: UUID)
    case updateProfile(ProfileRow)
    case track(AnalyticsRow)
    /// MetricKit crash/hang/launch data. Carries no user id (`client_diagnostics` has none).
    case diagnostic(DiagnosticRow)

    var kind: String {
        switch self {
        case .upsertManualEvent: "upsertManualEvent"
        case .deleteManualEvent: "deleteManualEvent"
        case .upsertEntry: "upsertEntry"
        case .deleteEntry: "deleteEntry"
        case .updateProfile: "updateProfile"
        case .track: "track"
        case .diagnostic: "diagnostic"
        }
    }

    var entryID: UUID? {
        switch self {
        case let .upsertEntry(row): row.id
        case let .deleteEntry(id): id
        default: nil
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
/// tests and previews use `FakeBackend`.
protocol Backend: Sendable {
    func push(_ mutation: Mutation) async throws
    func pullEntries() async throws -> [EntryDTO]
    func search(_ query: String, mode: SearchMode) async throws -> [SearchResultDTO]
    func setlist(eventID: UUID) async throws -> SetlistDTO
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
