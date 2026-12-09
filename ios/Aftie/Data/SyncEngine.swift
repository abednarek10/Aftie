import AftieCore
import AftieIngest
import Foundation
import Network
import Observation
import SwiftData

/// Offline-first sync, v2 (ARCHITECTURE §5.2).
///
///   UI change ──► SwiftData (instant) + PendingMutation (same save)
///                         │
///   sync(): push the outbox in batches of ≤ 100 to `apply_mutations` (client mutation ids make a
///           re-sent batch harmless) ──► `pull_changes(since:)` page by page ──► merge (dirty fields win)
///
/// Triggers: launch, foreground, after every local change, connectivity regained, and the daily
/// background refresh. Small pages merge on the main context; pages over
/// `backgroundMergeThreshold` rows merge on `BackgroundStore`.
///
/// Lifetime: the engine retains its `ModelContainer`, so a fire-and-forget `kick()` can never outlive
/// the store it writes to, and `shutdown()` stops it and waits for the run in flight (sign-out, tests).
@MainActor
@Observable
final class SyncEngine {
    private(set) var isSyncing = false
    private(set) var isOffline = false
    private(set) var pendingCount = 0
    private(set) var lastSyncedAt: Date?

    /// Called after a merge changes local data (widget refresh hooks in here).
    @ObservationIgnored var onLocalDataChanged: (() -> Void)?
    /// Pages with more rows than this merge off the main actor.
    @ObservationIgnored var backgroundMergeThreshold = 50

    private let context: ModelContext
    private let container: ModelContainer
    private let backend: Backend
    @ObservationIgnored private var rerunRequested = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var isShutDown = false
    @ObservationIgnored private var background: BackgroundStore?
    /// Outbox rows in the batch being sent. The store never folds a new change into one of these.
    @ObservationIgnored private(set) var inFlight: Set<UUID> = []

    static let batchLimit = 100
    static let pullPageSize = 500
    static let maxRejectedAttempts = 3
    static let maxTransientAttempts = 8

    init(context: ModelContext, backend: Backend) {
        self.context = context
        self.container = context.container
        self.backend = backend
        refreshPendingCount()
    }

    /// Fire-and-forget sync; coalesces overlapping requests. The task holds the engine, which holds
    /// the container, so the store outlives the run.
    func kick() {
        guard !isShutDown else { return }
        Task { await self.sync() }
    }

    /// Overlapping callers don't start a second run: they request one more pass and await the
    /// in-flight run, so `await sync()` always returns after everything queued so far was attempted.
    func sync() async {
        guard !isShutDown else { return }
        LaunchClock.shared.noteWork("sync")
        if let running {
            rerunRequested = true
            await running.value
            // The run may have made its last check before our request: then nobody ran it.
            if rerunRequested, !isShutDown { await sync() }
            return
        }
        // The task clears `running` itself, before anyone awaiting it resumes.
        let task = Task {
            await self.runPasses()
            self.running = nil
            self.isSyncing = false
        }
        running = task
        isSyncing = true
        await task.value
    }

    /// Waits for the run in flight, if any.
    func drain() async {
        while let running {
            await running.value
            await Task.yield()
        }
    }

    /// Stops syncing for good (sign-out, a torn-down test) and waits for the current run to stop.
    func shutdown() async {
        isShutDown = true
        await drain()
    }

    /// Synchronous half of `shutdown()`: no new passes, no more merges after the current await.
    func stop() { isShutDown = true }

    func isInFlight(_ id: UUID) -> Bool { inFlight.contains(id) }

    private func runPasses() async {
        repeat {
            rerunRequested = false
            guard !isShutDown else { break }
            let pushedAll = await pushOutbox()
            guard pushedAll, !isShutDown else { break } // offline or blocked; try again on next trigger
            do {
                try await pull()
                isOffline = false
                lastSyncedAt = .now
            } catch {
                isOffline = error.isOfflineError
            }
        } while rerunRequested && !isShutDown
        refreshPendingCount()
    }

    // MARK: - Push

    /// Sends the outbox in FIFO batches. Returns true when nothing sendable is left (rows held for an
    /// undo window don't count).
    @discardableResult
    func pushOutbox() async -> Bool {
        while !isShutDown {
            let rows = nextBatch()
            if rows.isEmpty { break }
            var items: [OutboxItem] = []
            var sendable: [PendingMutation] = []
            for row in rows {
                if let m = row.mutation {
                    items.append(OutboxItem(id: row.id, mutation: m))
                    sendable.append(row)
                } else {
                    context.delete(row) // undecodable (schema drift): drop rather than wedge the queue
                }
            }
            if sendable.isEmpty {
                try? context.save()
                continue
            }

            inFlight = Set(items.map(\.id))
            let results: [MutationResult]
            do {
                results = try await backend.apply(items)
                inFlight = []
            } catch {
                inFlight = []
                let e = SupabaseBackendErrorBridge.classify(error)
                switch e {
                case .offline, .notSignedIn:
                    isOffline = e == .offline
                case let .rejected(msg):
                    // The whole call was refused (a malformed batch). Blame the head; drop it after 3.
                    bump(sendable[0], error: msg, limit: Self.maxRejectedAttempts)
                case let .transient(msg):
                    bump(sendable[0], error: msg, limit: Self.maxTransientAttempts)
                }
                refreshPendingCount()
                return false
            }
            isOffline = false
            guard !isShutDown else { return false }
            if !settle(sendable, results: results) {
                refreshPendingCount()
                return false
            }
        }
        refreshPendingCount()
        return !isShutDown
    }

    /// Applies per-op results. Returns false if any op came back without a result.
    private func settle(_ rows: [PendingMutation], results: [MutationResult]) -> Bool {
        var byID: [UUID: MutationResult] = [:]
        for r in results { if let id = r.id { byID[id] = r } }
        var complete = true
        var resurrected = Set<UUID>()
        for (i, row) in rows.enumerated() {
            let id = row.id
            guard let r = byID[id] ?? (i < results.count && results[i].id == nil ? results[i] : nil) else {
                complete = false
                continue
            }
            switch r.status {
            case .ok:
                context.delete(row)
            case .rejected:
                // apply_mutations remembers the result per mutation id, so a retry gets the same answer:
                // dead-letter now rather than wedge the queue.
                row.lastError = r.code
                context.delete(row)
            case .conflict:
                if r.isGone, case let .patchEntry(entryID, _)? = row.mutation {
                    // Edited here, deleted elsewhere first: send the whole show back (resurrection).
                    if !resurrected.contains(entryID), let entry = context.entry(id: entryID), let full = EntryRow(entry) {
                        resurrected.insert(entryID)
                        if let again = try? PendingMutation(mutation: .upsertEntry(full), createdAt: row.createdAt) {
                            context.insert(again)
                        }
                        if let track = try? PendingMutation(mutation: .track(AnalyticsRow(
                            userID: entry.userID, name: "entry_edited", properties: ["fields": "resurrected"], occurredAt: .now))) {
                            context.insert(track)
                        }
                    }
                }
                context.delete(row)
            }
        }
        try? context.save()
        return complete
    }

    private func bump(_ row: PendingMutation, error: String, limit: Int) {
        row.attempts += 1
        row.lastError = error
        if row.attempts >= limit { context.delete(row) }
        try? context.save()
    }

    /// The oldest ≤ 100 rows that may be sent now, in FIFO order.
    private func nextBatch(now: Date = .now) -> [PendingMutation] {
        var d = FetchDescriptor<PendingMutation>(sortBy: [SortDescriptor(\.createdAt)])
        d.fetchLimit = Self.batchLimit * 2
        let rows = (try? context.fetch(d)) ?? []
        return Array(rows.lazy.filter { ($0.notBefore ?? .distantPast) <= now }.prefix(Self.batchLimit))
    }

    // MARK: - Pull

    /// Incremental pull from the stored cursor, page by page. `since = 0` (first sync, or the server
    /// asking for a resync once tombstones were pruned) is a full pull followed by a sweep.
    private func pull() async throws {
        var since = SyncMerge.cursor(in: context)
        var keep: Set<UUID>? = since == 0 ? [] : nil
        var report = MergeReport()
        var pages = 0
        while !isShutDown {
            let page = try await backend.pullChanges(since: since, limit: Self.pullPageSize)
            guard !isShutDown else { return }
            if page.resync {
                guard since > 0 else { break }
                since = 0
                keep = []
                continue
            }
            keep?.formUnion(page.entries.map(\.id))
            let last = !page.more
            // A full pull commits its cursor only at the end, so an interrupted one starts over.
            let cursor: Int64? = (keep == nil || last) ? page.next : nil
            let merged = try await merge(page, cursor: cursor, sweepKeeping: last ? keep : nil)
            report = report + merged
            since = page.next
            pages += 1
            if last || pages > 10_000 { break }
        }
        if report.changedAnything { onLocalDataChanged?() }
    }

    private func merge(_ page: ChangeSet, cursor: Int64?, sweepKeeping: Set<UUID>?) async throws -> MergeReport {
        if page.rowCount > backgroundMergeThreshold || (sweepKeeping?.count ?? 0) > backgroundMergeThreshold {
            let store: BackgroundStore
            if let background {
                store = background
            } else {
                store = await BackgroundStore.make(container)
                background = store
            }
            let report = try await store.apply(page, cursor: cursor, sweepKeeping: sweepKeeping)
            await Task.yield() // let the main context take in the background save before anyone reads
            return report
        }
        return try SyncMerge.apply(page, in: context, cursor: cursor, sweepKeeping: sweepKeeping)
    }

    /// A full set of server entries (Stage 1 shape), merged on the main context with a sweep:
    /// server wins, except for entries and fields with unsynced local changes.
    func merge(_ remote: [EntryDTO]) {
        _ = try? SyncMerge.apply(ChangeSet(fullPull: remote), in: context, sweepKeeping: Set(remote.map(\.id)))
        onLocalDataChanged?()
    }

    /// The search corpus, built off the main actor.
    func searchCorpus() async -> [SearchDoc] {
        let store: BackgroundStore
        if let background {
            store = background
        } else {
            store = await BackgroundStore.make(container)
            background = store
        }
        return await store.searchCorpus()
    }

    func refreshPendingCount() {
        pendingCount = (try? context.fetchCount(FetchDescriptor<PendingMutation>())) ?? 0
    }
}

extension EntryRow {
    /// The entry's full current state, for `entry.insert`.
    init?(_ entry: Entry) {
        guard let eventID = entry.event?.id ?? entry.eventID else { return nil }
        self.init(id: entry.id, userID: entry.userID, eventID: eventID, status: entry.status, rating: entry.rating,
                  caption: entry.caption, setsSeen: entry.setsSeen, isPrivate: entry.isPrivate, addedVia: entry.addedViaRaw)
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
