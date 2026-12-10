import AftieCore
import AftieIngest
import Foundation
import Observation

/// Search as you type, local first (ARCHITECTURE §2.3, M4):
///
///   keystroke ─► LocalSearchIndex (on-device, synchronous) ─► rows render at once, no spinner
///             └► after a 120ms pause: `events/search` v2 (upcoming and past together) ─► SearchMerger
///                appends what's new below the rows already shown; nothing already on screen moves.
///
/// One field, no mode: the date decides whether a show is coming up or already been.
@MainActor
@Observable
final class SearchController {
    enum Phase: Equatable { case idle, searching, loaded, offline, failed }
    enum LinkPhase: Equatable { case idle, resolving, unreadable, offline }
    enum Outcome { case added(Entry), open(UUID), failed }

    var query = "" {
        didSet { if query != oldValue { run() } }
    }

    private(set) var rows: [SearchRow] = []
    private(set) var phase: Phase = .idle
    /// A request is in flight: the field's underline sweeps (a `FaderLine`, never a spinner).
    private(set) var isFetching = false
    /// The request has taken longer than 150ms with nothing back yet: skeleton rows under the results.
    private(set) var showsSkeleton = false
    private(set) var linkRows: [SearchRow] = []
    private(set) var linkPhase: LinkPhase = .idle

    @ObservationIgnored let store: ShowStore
    @ObservationIgnored private var index = LocalSearchIndex()
    @ObservationIgnored private var catalog: [UUID: CatalogEventDTO] = [:]
    @ObservationIgnored private var remote: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored var today = ShowDay.today()

    static let debounce: Duration = .milliseconds(120)
    static let skeletonDelay: Duration = .milliseconds(150)
    static let repollDelay: Duration = .milliseconds(1_500)
    /// Remote pages by normalised query, for this session (64 entries, least recently used out).
    private static var cache = RemoteCache(capacity: 64)

    init(store: ShowStore) {
        self.store = store
    }

    /// Loads the on-device corpus (off the main actor). Typing before it lands still works: remote
    /// results arrive as usual and local ones join on the next keystroke.
    func start() async {
        guard !started else { return }
        started = true
        let docs = await store.searchCorpus()
        var fresh = LocalSearchIndex(docs)
        for doc in index.docs { fresh.upsert(doc) }
        index = fresh
        if !query.isEmpty, phase != .loaded {
            let q = SearchQuery(query, today: today)
            rows = SearchMerger.merge(shown: rows, incoming: SearchMerger.arrange(localRows(q)))
        }
    }

    var hasResults: Bool { !rows.isEmpty }

    /// More than 20 past shows: suggest a year (DESIGN §4.4).
    var suggestsYear: Bool { rows.filter { $0.group == .alreadyBeen }.count > 20 && SearchQuery(query, today: today).year == nil }

    // MARK: - Typing

    private func run() {
        remote?.cancel()
        isFetching = false
        showsSkeleton = false
        let q = SearchQuery(query, today: today)
        rows = SearchMerger.arrange(localRows(q))
        guard q.isSearchable else {
            phase = .idle
            return
        }
        phase = .searching
        let key = Self.key(q)
        if let cached = Self.cache[key] {
            absorb(cached.results)
            phase = .loaded
            if !cached.partial { return }
        }
        let raw = query
        remote = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled, let self else { return }
            await self.fetch(raw, key: key, repoll: true)
        }
    }

    private func fetch(_ raw: String, key: String, repoll: Bool) async {
        isFetching = true
        let skeleton = Task { [weak self] in
            try? await Task.sleep(for: Self.skeletonDelay)
            guard !Task.isCancelled else { return }
            self?.showsSkeleton = true
        }
        defer {
            skeleton.cancel()
            if raw == query {
                isFetching = false
                showsSkeleton = false
            }
        }
        do {
            let page = try await store.searchRemote(raw)
            guard !Task.isCancelled, raw == query else { return }
            Self.cache[key] = page
            absorb(page.results)
            phase = .loaded
            // A source missed the server's deadline: ask once more shortly, from its cache.
            if page.partial, repoll {
                try? await Task.sleep(for: Self.repollDelay)
                guard !Task.isCancelled, raw == query else { return }
                await fetch(raw, key: key, repoll: false)
            }
        } catch {
            guard !Task.isCancelled, raw == query else { return }
            if error.isOfflineError {
                phase = .offline
            } else {
                phase = rows.isEmpty ? .failed : .loaded
            }
        }
    }

    private func localRows(_ q: SearchQuery) -> [SearchRow] {
        guard !q.tokens.isEmpty else { return [] }
        return index.query(q, today: today).map { SearchMerger.row($0.doc, today: today) }
    }

    private func absorb(_ results: [CatalogEventDTO]) {
        var incoming: [SearchRow] = []
        for r in results {
            catalog[r.eventID] = r
            let row = remoteRow(r)
            incoming.append(row)
            index.upsert(SearchDoc(eventID: r.eventID, entryID: row.entryID, title: r.title, eventName: r.name,
                                   lineup: (r.lineup ?? []).map(\.name), venue: r.venue?.name, city: r.venue?.city,
                                   day: r.startsOn, endDay: r.endsOn, isFestival: r.type == .festival, songCount: r.songCount))
        }
        rows = SearchMerger.merge(shown: rows, incoming: incoming)
    }

    private func remoteRow(_ r: CatalogEventDTO) -> SearchRow {
        let mine = store.entry(forEventID: r.eventID)
        return SearchRow(id: r.eventID,
                         group: SearchMerger.group(day: r.startsOn, endDay: r.endsOn, today: today, mine: mine != nil),
                         title: r.title, venue: r.venue?.name, city: r.venue?.city, day: r.startsOn, endDay: r.endsOn,
                         isFestival: r.type == .festival, songCount: r.songCount, entryID: mine?.id, origin: .remote)
    }

    static func key(_ q: SearchQuery) -> String {
        q.text + (q.year.map { " \($0)" } ?? "")
    }

    // MARK: - Choosing

    /// A tap on a row: your own show opens; anything else is added (the date decides its status).
    func choose(_ row: SearchRow) -> Outcome {
        if let id = row.entryID.flatMap({ store.entry(id: $0)?.id }) ?? store.entry(forEventID: row.id)?.id {
            return .open(id)
        }
        do {
            if let dto = catalog[row.id] {
                let fromLink = linkRows.contains { $0.id == row.id }
                return .added(try store.add(dto, source: fromLink ? .link : .search))
            }
            if let entry = try store.addKnownEvent(row.id) { return .added(entry) }
        } catch {}
        return .failed
    }

    // MARK: - Pasted links

    /// "Paste ticket link": the link is stripped to the event page on the phone, then resolved.
    func paste(_ url: URL) {
        linkPhase = .resolving
        linkRows = []
        store.track("link_pasted")
        Task { [weak self] in
            guard let self else { return }
            do {
                let events = try await self.store.resolveLink(url)
                for e in events { self.catalog[e.eventID] = e }
                self.linkRows = events.map(self.remoteRow)
                self.linkPhase = events.isEmpty ? .unreadable : .idle
            } catch {
                self.linkPhase = error.isOfflineError ? .offline : .unreadable
            }
        }
    }
}

/// A tiny LRU for remote search pages.
struct RemoteCache {
    let capacity: Int
    private var pages: [String: SearchPage] = [:]
    private var order: [String] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    subscript(key: String) -> SearchPage? {
        get { pages[key] }
        set {
            order.removeAll { $0 == key }
            guard let newValue else {
                pages[key] = nil
                return
            }
            pages[key] = newValue
            order.append(key)
            if order.count > capacity {
                pages[order.removeFirst()] = nil
            }
        }
    }
}
