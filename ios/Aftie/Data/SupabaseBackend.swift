import AftieIngest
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

    private var decoder: JSONDecoder { WireDates.decoder }

    /// Sync v2 push: one `apply_mutations` RPC per batch (security invoker, so RLS applies).
    func apply(_ batch: [OutboxItem]) async throws -> [MutationResult] {
        try await mapErrors {
            let ops = try batch.map(WireMutation.encode)
            let data = try await client.rpc("apply_mutations", params: ApplyMutationsParams(batch: ops)).execute().data
            return try decoder.decode(ApplyMutationsResponse.self, from: data).results
        }
    }

    /// Sync v2 pull: one page of `pull_changes`.
    func pullChanges(since: Int64, limit: Int) async throws -> ChangeSet {
        try await mapErrors {
            let data = try await client.rpc("pull_changes", params: PullChangesParams(since: since, lim: limit)).execute().data
            return try decoder.decode(ChangeSet.self, from: data)
        }
    }

    func search(_ query: String, mode: SearchMode) async throws -> SearchPage {
        try await mapErrors {
            try await client.functions.invoke(
                "events/search",
                options: FunctionInvokeOptions(body: SearchRequestV2(q: query, mode: mode)),
                decoder: decoder
            )
        }
    }

    /// The URL was already reduced to scheme, host and path on the device (`PastedLink`).
    func resolveURL(_ url: URL) async throws -> ResolveURLResult {
        try await mapErrors {
            try await client.functions.invoke(
                "events/resolve-url",
                options: FunctionInvokeOptions(body: ResolveURLRequest(url: url.absoluteString)),
                decoder: decoder
            )
        }
    }

    /// Find my shows: tuples only (artist and/or venue, city, vendor venue id, day). Never coordinates,
    /// counts or calendar text (`IngestCandidate.tuple` builds them from a whitelist).
    func resolve(_ tuples: [ResolveTuple]) async throws -> [[CatalogMatch<CatalogEventDTO>]?] {
        guard !tuples.isEmpty else { return [] }
        let response: ResolveResponse = try await mapErrors {
            try await client.functions.invoke(
                "events/resolve",
                options: FunctionInvokeOptions(body: ResolveRequest(tuples: tuples)),
                decoder: decoder
            )
        }
        return response.answers(tupleCount: tuples.count)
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
