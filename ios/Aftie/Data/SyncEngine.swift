import AftieCore
import Foundation
import Network
import Observation
import SwiftData

/// Offline-first sync.
///
///   UI change ──► SwiftData (instant) + PendingMutation (same save)
///                         │
///   sync(): push outbox FIFO ──► pull entries ──► merge (local unsynced edits win)
///
/// Triggers: launch, foreground, after every local change, connectivity regained,
/// and the daily background refresh.
@MainActor
@Observable
final class SyncEngine {
    private(set) var isSyncing = false
    private(set) var isOffline = false
    private(set) var pendingCount = 0
    private(set) var lastSyncedAt: Date?

    /// Called after a merge changes local data (widget refresh hooks in here).
    @ObservationIgnored var onLocalDataChanged: (() -> Void)?

    private let context: ModelContext
    private let backend: Backend
    @ObservationIgnored private var rerunRequested = false

    static let maxRejectedAttempts = 3
    static let maxTransientAttempts = 8

    init(context: ModelContext, backend: Backend) {
        self.context = context
        self.backend = backend
        refreshPendingCount()
    }

    /// Fire-and-forget sync; coalesces overlapping requests.
    func kick() {
        Task { await sync() }
    }

    /// Overlapping callers don't start a second run: they request one more pass and await the
    /// in-flight run, so `await sync()` always returns after everything queued so far was attempted.
    func sync() async {
        LaunchClock.shared.noteWork("sync")
        if let running {
            rerunRequested = true
            await running.value
            return
        }
        let task = Task { await self.runPasses() }
        running = task
        isSyncing = true
        await task.value
        running = nil
        isSyncing = false
    }

    @ObservationIgnored private var running: Task<Void, Never>?

    private func runPasses() async {
        repeat {
            rerunRequested = false
            let pushedAll = await pushOutbox()
            guard pushedAll else { break } // offline or blocked; try again on next trigger
            do {
                let remote = try await backend.pullEntries()
                merge(remote)
                isOffline = false
                lastSyncedAt = .now
            } catch {
                isOffline = error.isOfflineError
            }
        } while rerunRequested
        refreshPendingCount()
    }

    /// Returns true when the outbox is empty afterwards.
    @discardableResult
    func pushOutbox() async -> Bool {
        while let next = oldestPending() {
            guard let mutation = next.mutation else {
                context.delete(next) // undecodable (schema drift) — drop rather than wedge the queue
                try? context.save()
                continue
            }
            do {
                try await backend.push(mutation)
                context.delete(next)
                try? context.save()
                isOffline = false
            } catch {
                let e = SupabaseBackendErrorBridge.classify(error)
                switch e {
                case .offline, .notSignedIn:
                    isOffline = e == .offline
                    refreshPendingCount()
                    return false
                case let .rejected(msg):
                    next.attempts += 1
                    next.lastError = msg
                    if next.attempts >= Self.maxRejectedAttempts {
                        // Dead-letter: the server will never accept this. Don't let it block the queue.
                        context.delete(next)
                        try? context.save()
                        continue
                    }
                    try? context.save()
                    refreshPendingCount()
                    return false
                case let .transient(msg):
                    next.attempts += 1
                    next.lastError = msg
                    if next.attempts >= Self.maxTransientAttempts { context.delete(next) }
                    try? context.save()
                    refreshPendingCount()
                    return false
                }
            }
        }
        refreshPendingCount()
        return true
    }

    /// Server is the source of truth, except for entries with unsynced local changes.
    func merge(_ remote: [EntryDTO]) {
        let pending = (try? context.fetch(FetchDescriptor<PendingMutation>())) ?? []
        let dirty = Set(pending.compactMap(\.entryID))
        let remoteIDs = Set(remote.map(\.id))

        for dto in remote where !dirty.contains(dto.id) {
            let event = context.upsert(dto.event)
            // Same show added on two devices offline → server kept one; drop our duplicate.
            if let dup = context.entry(forEventID: event.id), dup.id != dto.id, !dirty.contains(dup.id) {
                context.delete(dup)
            }
            let entry = context.entry(id: dto.id) ?? {
                let e = Entry(id: dto.id, userID: dto.userID, event: event, status: dto.status)
                context.insert(e)
                return e
            }()
            entry.event = event
            entry.status = dto.status
            entry.rating = dto.rating
            entry.caption = dto.caption
            entry.setsSeen = dto.setsSeen
            entry.isPrivate = dto.isPrivate
            entry.createdAt = dto.createdAt
            entry.updatedAt = dto.updatedAt
            entry.syncDenormalizedDates()
        }

        // Deleted elsewhere: present locally, absent remotely, and not waiting to be pushed.
        let local = (try? context.fetch(FetchDescriptor<Entry>())) ?? []
        for entry in local where !remoteIDs.contains(entry.id) && !dirty.contains(entry.id) {
            context.delete(entry)
        }
        try? context.save()
        onLocalDataChanged?()
    }

    func refreshPendingCount() {
        pendingCount = (try? context.fetchCount(FetchDescriptor<PendingMutation>())) ?? 0
    }

    private func oldestPending() -> PendingMutation? {
        var d = FetchDescriptor<PendingMutation>(sortBy: [SortDescriptor(\.createdAt)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
}

/// Keeps error classification in one place without making SyncEngine import Supabase.
enum SupabaseBackendErrorBridge {
    static func classify(_ error: Error) -> BackendError {
        if let e = error as? BackendError { return e }
        if error.isOfflineError { return .offline }
        return .transient(String(describing: error))
    }
}

/// Watches connectivity and kicks a sync the moment we're back online.
@MainActor
@Observable
final class Connectivity {
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()
    private var started = false
    var onReconnect: (() -> Void)?

    init() {}

    /// Starts watching the network. Called after the first frame, never at launch.
    func start() {
        guard !started else { return }
        started = true
        LaunchClock.shared.noteWork("connectivity.start")
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if online && wasOffline { self.onReconnect?() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "aftie.connectivity"))
    }

    deinit { monitor.cancel() }
}
