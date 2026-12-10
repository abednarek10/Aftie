import AftieCore
import AftieIngest
import Foundation
import Supabase

/// Builds the Supabase client once, on first use, from whichever thread asks first.
/// Nothing touches it before the first frame: a returning user's Home renders from SwiftData alone,
/// and the sign-in screen builds it only when the Apple button completes.
final class SupabaseClientProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: SupabaseClient?

    var client: SupabaseClient {
        lock.withLock {
            if let cached { return cached }
            LaunchClock.shared.noteWork("supabase.client")
            let c = LaunchClock.shared.measure("supabase.client") { AppConfig.makeClient() }
            cached = c
            return c
        }
    }
}

/// A `Backend` whose real implementation is created on first call, so the sync engine and store
/// can exist at launch without the network stack.
final class LazyBackend: Backend, @unchecked Sendable {
    private let lock = NSLock()
    private var resolved: Backend?
    private let make: @Sendable () -> Backend

    init(_ make: @escaping @Sendable () -> Backend) {
        self.make = make
    }

    private var backend: Backend {
        lock.withLock {
            if let resolved { return resolved }
            let b = make()
            resolved = b
            return b
        }
    }

    func apply(_ batch: [OutboxItem]) async throws -> [MutationResult] { try await backend.apply(batch) }
    func pullChanges(since: Int64, limit: Int) async throws -> ChangeSet { try await backend.pullChanges(since: since, limit: limit) }
    func search(_ query: String, mode: SearchMode) async throws -> SearchPage { try await backend.search(query, mode: mode) }
    func resolveURL(_ url: URL) async throws -> ResolveURLResult { try await backend.resolveURL(url) }
    func setlist(eventID: UUID) async throws -> SetlistDTO { try await backend.setlist(eventID: eventID) }
    func resolve(_ tuples: [ResolveTuple]) async throws -> [[CatalogMatch<CatalogEventDTO>]?] { try await backend.resolve(tuples) }
}

/// Everything that starts after the first frame (`AppModel.startServices()`): auth, MetricKit.
/// Sync, widget, connectivity and background refresh are kicked from `AppModel` once this exists.
@MainActor
final class AppServices {
    private let clients: SupabaseClientProvider?
    private var authService: AuthService?
    let metrics: MetricsSubscriber

    /// `clients` is nil when running against the in-memory fake backend (UI tests, previews).
    init(clients: SupabaseClientProvider?, metrics: MetricsSubscriber = MetricsSubscriber()) {
        self.clients = clients
        self.metrics = metrics
    }

    /// Built lazily: the first caller pays for the Supabase client (Keychain read included).
    var auth: AuthService? {
        if let authService { return authService }
        guard let clients else { return nil }
        let a = AuthService(client: clients.client)
        authService = a
        return a
    }
}
