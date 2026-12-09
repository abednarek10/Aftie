import Foundation
import Supabase

/// Reads the Supabase project URL + publishable key from Info.plist (populated from
/// Config/Supabase.xcconfig at build time). These are *public* identifiers: the
/// publishable key grants nothing beyond what RLS allows an anonymous caller (which is nothing).
/// No third-party API keys ever ship in the app — setlist.fm is called only by the Edge Function.
enum AppConfig {
    static var supabaseURL: URL {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String,
              let url = URL(string: s), url.host != nil else {
            fatalError("SUPABASE_URL missing — copy ios/Config/Supabase.example.xcconfig to Supabase.xcconfig")
        }
        return url
    }

    static var supabasePublishableKey: String {
        guard let k = Bundle.main.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String, !k.isEmpty else {
            fatalError("SUPABASE_PUBLISHABLE_KEY missing — see ios/Config/Supabase.example.xcconfig")
        }
        return k
    }

    static func makeClient() -> SupabaseClient {
        SupabaseClient(supabaseURL: supabaseURL, supabaseKey: supabasePublishableKey)
    }
}

final class SupabaseBackend: Backend, @unchecked Sendable {
    // SupabaseClient is thread-safe; @unchecked because it isn't annotated Sendable in all versions.
    let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func push(_ mutation: Mutation) async throws {
        try await mapErrors {
            switch mutation {
            case let .upsertManualEvent(bundle):
                if let venue = bundle.venue {
                    try await client.from("venues").upsert(venue, onConflict: "id", returning: .minimal).execute()
                }
                try await client.from("artists").upsert(bundle.artist, onConflict: "id", returning: .minimal).execute()
                try await client.from("events").upsert(bundle.event, onConflict: "id", returning: .minimal).execute()
                // Manual events have exactly one billed artist; replace the lineup.
                try await client.from("event_artists").delete().eq("event_id", value: bundle.event.id.uuidString).execute()
                try await client.from("event_artists")
                    .insert(EventArtistRow(eventID: bundle.event.id, artistID: bundle.artist.id, billingOrder: 0), returning: .minimal)
                    .execute()

            case let .deleteManualEvent(eventID):
                // Cascades to the entry + lineup. Private rows only (RLS enforces this).
                try await client.from("events").delete().eq("id", value: eventID.uuidString).execute()

            case let .upsertEntry(row):
                // Conflict on (user_id, event_id): if another device already added this show,
                // last write wins and the server keeps a single entry.
                try await client.from("entries").upsert(row, onConflict: "user_id,event_id", returning: .minimal).execute()

            case let .deleteEntry(id):
                try await client.from("entries").delete().eq("id", value: id.uuidString).execute()

            case let .updateProfile(row):
                try await client.from("profiles").update(["display_name": row.displayName]).eq("id", value: row.id.uuidString).execute()

            case let .track(row):
                try await client.from("analytics_events").insert(row, returning: .minimal).execute()

            case let .diagnostic(row):
                // Insert-only table: no select grant, so never ask for the row back.
                try await client.from("client_diagnostics").insert(row, returning: .minimal).execute()
            }
        }
    }

    func pullEntries() async throws -> [EntryDTO] {
        try await mapErrors {
            try await client.from("entries").select(EntryDTO.selectQuery).execute().value
        }
    }

    func search(_ query: String, mode: SearchMode) async throws -> [SearchResultDTO] {
        try await mapErrors {
            let res: SearchResponseDTO = try await client.functions.invoke(
                "events/search",
                options: FunctionInvokeOptions(body: SearchRequest(q: query, mode: mode)),
                decoder: decoder
            )
            return res.results
        }
    }

    func setlist(eventID: UUID) async throws -> SetlistDTO {
        try await mapErrors {
            try await client.functions.invoke(
                "events/setlist",
                options: FunctionInvokeOptions(body: ["event_id": eventID.uuidString]),
                decoder: decoder
            )
        }
    }

    // MARK: - Error classification

    private func mapErrors<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch {
            throw Self.classify(error)
        }
    }

    static func classify(_ error: Error) -> BackendError {
        if let e = error as? BackendError { return e }
        if error.isOfflineError { return .offline }
        if let pg = error as? PostgrestError {
            let code = pg.code ?? ""
            // 22xxx data exception, 23xxx constraint, 42xxx RLS/privilege, PGRST1xx/2xx request errors.
            if code.hasPrefix("22") || code.hasPrefix("23") || code.hasPrefix("42")
                || code.hasPrefix("PGRST1") || code.hasPrefix("PGRST2") {
                return .rejected("\(code) \(pg.message)")
            }
            return .transient("\(code) \(pg.message)")
        }
        if let fx = error as? FunctionsError, case let .httpError(status, _) = fx {
            if status == 401 { return .notSignedIn }
            return (400..<500).contains(status) ? .rejected("function \(status)") : .transient("function \(status)")
        }
        if error is AuthError { return .notSignedIn }
        return .transient(String(describing: error))
    }
}

/// Wraps Supabase Auth. Sign in with Apple only.
@MainActor
final class AuthService {
    let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    /// The locally stored session's user, if any. Available offline (no network round-trip),
    /// which is what lets the app open in airplane mode.
    var storedUserID: UUID? { client.auth.currentUser?.id }

    func signInWithApple(idToken: String, rawNonce: String) async throws -> UUID {
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: rawNonce)
        )
        return session.user.id
    }

    func signOut() async {
        try? await client.auth.signOut()
    }

    /// Emits user id (or nil) on sign-in / sign-out / token events.
    func changes() -> AsyncStream<(signedOut: Bool, userID: UUID?)> {
        AsyncStream { continuation in
            let task = Task {
                for await (event, session) in client.auth.authStateChanges {
                    continuation.yield((event == .signedOut, session?.user.id))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
