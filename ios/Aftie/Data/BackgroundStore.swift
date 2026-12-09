import AftieCore
import AftieIngest
import Foundation
import SwiftData

/// Off-main SwiftData work (ARCHITECTURE §2.2): big sync merges and the search corpus. Anything that
/// touches more than ~50 rows runs here so the main actor keeps its frame budget; single-show user
/// writes stay on the main context so the UI reflects them on the same frame.
///
/// Every save here reaches the main context through the shared container (SwiftData merges saves
/// into the main context), and `@Query` views refresh from it.
@ModelActor
actor BackgroundStore {
    /// Builds the store off the main thread: a `@ModelActor` created on the main thread would run its
    /// context there.
    static func make(_ container: ModelContainer) async -> BackgroundStore {
        await Task.detached(priority: .utility) { BackgroundStore(modelContainer: container) }.value
    }

    func apply(_ page: ChangeSet, cursor: Int64?, sweepKeeping: Set<UUID>?) throws -> MergeReport {
        // Chunked: entries in slices of 200 per save, catalog rows with the first slice.
        let chunk = 200
        guard page.entries.count > chunk else {
            return try SyncMerge.apply(page, in: modelContext, cursor: cursor, sweepKeeping: sweepKeeping)
        }
        var report = MergeReport()
        var start = 0
        while start < page.entries.count {
            let end = min(start + chunk, page.entries.count)
            let first = start == 0
            let last = end == page.entries.count
            var slice = ChangeSet(entries: Array(page.entries[start..<end]))
            if first {
                slice.venues = page.venues
                slice.artists = page.artists
                slice.events = page.events
            }
            if last { slice.tombstones = page.tombstones }
            let part = try SyncMerge.apply(slice, in: modelContext, cursor: last ? cursor : nil,
                                           sweepKeeping: last ? sweepKeeping : nil)
            report = report + part
            start = end
        }
        return report
    }

    /// Value-type snapshot of everything the on-device search index needs: the user's own shows and
    /// the recently seen catalog (ARCHITECTURE §2.3).
    func searchCorpus() -> [SearchDoc] {
        SearchCorpus.docs(in: modelContext)
    }
}

/// Builds `SearchDoc`s from SwiftData. Used by `BackgroundStore` and, for small stores, the main actor.
enum SearchCorpus {
    /// Catalog rows seen in search within this window stay searchable offline.
    static let catalogWindowDays = 180
    static let catalogCap = 2_000

    static func docs(in context: ModelContext, now: Date = .now) -> [SearchDoc] {
        var docs: [SearchDoc] = []
        var mine = Set<UUID>()
        let entries = (try? context.fetch(FetchDescriptor<Entry>())) ?? []
        for e in entries {
            guard let ev = e.event else { continue }
            mine.insert(ev.id)
            docs.append(doc(ev, entryID: e.id))
        }
        let since = now.addingTimeInterval(-Double(catalogWindowDays) * 86_400)
        var d = FetchDescriptor<LiveEvent>(predicate: #Predicate { $0.catalogSeenAt != nil },
                                           sortBy: [SortDescriptor(\.catalogSeenAt, order: .reverse)])
        d.fetchLimit = catalogCap
        for ev in (try? context.fetch(d)) ?? [] where !mine.contains(ev.id) && (ev.catalogSeenAt ?? .distantPast) > since {
            docs.append(doc(ev, entryID: nil))
        }
        return docs
    }

    static func doc(_ ev: LiveEvent, entryID: UUID?) -> SearchDoc {
        let lineup = ev.lineup.sorted { $0.billingOrder < $1.billingOrder }.compactMap { $0.artist?.name }
        let title = ev.type == .festival ? ev.name : (lineup.first ?? ev.name)
        return SearchDoc(eventID: ev.id, entryID: entryID, title: title, eventName: ev.name, lineup: lineup,
                         venue: ev.venue?.name, city: ev.venue?.city, day: ev.start, endDay: ev.end,
                         isFestival: ev.type == .festival, songCount: ev.songCount)
    }

    /// Drops the oldest unreferenced catalog rows above the cap (DATA_MODEL §18: a row an entry
    /// references is never evicted).
    static func evict(in context: ModelContext, cap: Int = catalogCap) {
        let d = FetchDescriptor<LiveEvent>(predicate: #Predicate { $0.catalogSeenAt != nil },
                                           sortBy: [SortDescriptor(\.catalogSeenAt, order: .reverse)])
        let seen = (try? context.fetch(d)) ?? []
        guard seen.count > cap else { return }
        for ev in seen.dropFirst(cap) where context.entry(forEventID: ev.id) == nil {
            context.delete(ev)
        }
    }
}
