#if DEBUG
import AftieCore
import AftieIngest
import Foundation

/// In-memory server for unit tests, previews and UI tests. It follows the Sync v2 contract of
/// `apply_mutations` / `pull_changes` closely enough to prove the client: row versions from one
/// counter, tombstones, an idempotency ledger keyed by client mutation id, field-level patches,
/// `conflict: gone` for a patch on a deleted row, folding a second insert of the same show, and
/// `resync` once tombstones are pruned. It can be switched "offline" and can lose a response.
actor FakeBackend: Backend {
    struct ServerEntry: Sendable {
        var id: UUID
        var userID: UUID
        var eventID: UUID
        var status: EntryStatus
        var rating: Int?
        var caption: String?
        var setsSeen: [UUID]
        var isPrivate: Bool
        var addedVia: String?
        var createdAt: Date
        var updatedAt: Date
        var rowVersion: Int64
    }

    private(set) var pushed: [Mutation] = []
    private(set) var analytics: [AnalyticsRow] = []
    private(set) var diagnostics: [DiagnosticRow] = []
    /// `entry_photos` rows: opaque cloud identifiers only.
    private(set) var photos: [EntryPhotoRow] = []
    /// `apply_mutations` calls, and how many ops each carried.
    private(set) var applyCalls = 0
    private(set) var batchSizes: [Int] = []
    private(set) var pullCalls = 0
    private(set) var lastPullSince: Int64 = -1
    /// Entries in the most recent `pull_changes` page.
    private(set) var lastPullEntryCount = 0
    private(set) var resolvedURLs: [URL] = []
    private(set) var searches: [String] = []
    /// Every `/resolve` call's tuples, and the exact JSON body the real backend would send
    /// (Find my shows privacy tests read these).
    private(set) var resolveCalls: [[ResolveTuple]] = []
    private(set) var resolveBodies: [Data] = []
    /// Seconds per `/resolve` call (the M8 acceptance runs the reveal at 300ms per batch).
    var resolveDelay: Double = 0
    /// Shows `/resolve` can find besides the search catalog (the seeded scan fixture's nights).
    var resolveCatalog: [CatalogEventDTO] = []
    var resolveStagger = false

    private var version: Int64 = 0
    private var events: [UUID: EventDTO] = [:]
    private var eventVersions: [UUID: Int64] = [:]
    private var entries: [UUID: ServerEntry] = [:]
    private var tombstones: [ChangeSet.Tombstone] = []
    private var tombstoneFloor: Int64 = 0
    private var ledger: [UUID: MutationResult] = [:]
    private var dropNextResponse = false

    var isOnline = true
    var cannedResults: [CatalogEventDTO] = []
    var cannedLink: [CatalogEventDTO] = []
    /// Seconds to wait before answering a search (UI tests check nothing spins meanwhile).
    var searchDelay: Double = 0

    init(seedEvents: [EventDTO] = [], seedEntries: [EntryDTO] = [], catalog: [CatalogEventDTO] = [], searchDelay: Double = 0,
         resolveCatalog: [CatalogEventDTO] = [], resolveDelay: Double = 0, resolveStagger: Bool = false) {
        var v: Int64 = 0
        var evs: [UUID: EventDTO] = [:]
        var evVersions: [UUID: Int64] = [:]
        var rows: [UUID: ServerEntry] = [:]
        for e in seedEvents + seedEntries.map(\.event) {
            v += 1
            evs[e.id] = e
            evVersions[e.id] = v
        }
        for dto in seedEntries {
            v += 1
            rows[dto.id] = ServerEntry(id: dto.id, userID: dto.userID, eventID: dto.event.id, status: dto.status, rating: dto.rating,
                                       caption: dto.caption, setsSeen: dto.setsSeen, isPrivate: dto.isPrivate, addedVia: nil,
                                       createdAt: dto.createdAt, updatedAt: dto.updatedAt, rowVersion: v)
        }
        version = v
        events = evs
        eventVersions = evVersions
        entries = rows
        cannedResults = catalog
        self.searchDelay = searchDelay
        self.resolveCatalog = resolveCatalog
        self.resolveDelay = resolveDelay
        self.resolveStagger = resolveStagger
    }

    // MARK: - Test hooks

    func setOnline(_ online: Bool) { isOnline = online }
    func setResults(_ r: [CatalogEventDTO]) { cannedResults = r }
    func setLinkResults(_ r: [CatalogEventDTO]) { cannedLink = r }
    func setSearchDelay(_ seconds: Double) { searchDelay = seconds }
    func setResolveCatalog(_ r: [CatalogEventDTO]) { resolveCatalog = r }
    func setResolveDelay(_ seconds: Double) { resolveDelay = seconds }
    func seed(event: EventDTO) { putEvent(event) }
    /// The next `apply` is applied but its response is lost (the client must re-send, harmlessly).
    func loseNextResponse() { dropNextResponse = true }

    func serverEntries() -> [EntryDTO] {
        entries.values.compactMap { e in
            guard let event = events[e.eventID] else { return nil }
            return EntryDTO(id: e.id, userID: e.userID, status: e.status, rating: e.rating, caption: e.caption, setsSeen: e.setsSeen,
                            isPrivate: e.isPrivate, createdAt: e.createdAt, updatedAt: e.updatedAt, event: event)
        }
    }

    func serverEntry(_ id: UUID) -> ServerEntry? { entries[id] }

    /// Simulate a delete made on another device.
    func remoteDelete(entryID: UUID) {
        guard entries.removeValue(forKey: entryID) != nil else { return }
        tombstone("entry", entryID)
    }

    /// Simulate an edit made on another device (only the given fields change).
    func remoteEdit(entryID: UUID, rating: Int?? = nil, caption: String?? = nil) {
        guard var e = entries[entryID] else { return }
        if let rating { e.rating = rating }
        if let caption { e.caption = caption }
        version += 1
        e.rowVersion = version
        entries[entryID] = e
    }

    /// Tombstones older than the retention window are gone: older cursors must resync.
    func pruneTombstones() {
        tombstoneFloor = version
        tombstones.removeAll()
    }

    // MARK: - Backend

    func apply(_ batch: [OutboxItem]) async throws -> [MutationResult] {
        guard isOnline else { throw BackendError.offline }
        guard batch.count <= 100 else { throw BackendError.rejected("22023 at most 100 mutations per batch") }
        applyCalls += 1
        batchSizes.append(batch.count)
        var results: [MutationResult] = []
        for item in batch {
            if let prior = ledger[item.id] {
                results.append(MutationResult(id: prior.id, status: prior.status, code: prior.code, rowID: prior.rowID,
                                              rowVersion: prior.rowVersion, replayed: true))
                continue
            }
            pushed.append(item.mutation)
            let r = applyOne(item)
            ledger[item.id] = r
            results.append(r)
        }
        if dropNextResponse {
            dropNextResponse = false
            throw BackendError.offline
        }
        return results
    }

    private func applyOne(_ item: OutboxItem) -> MutationResult {
        let ok = { (row: UUID?, v: Int64?) in MutationResult(id: item.id, status: .ok, rowID: row, rowVersion: v) }
        switch item.mutation {
        case let .upsertManualEvent(b):
            putEvent(EventDTO(
                id: b.event.id, type: b.event.type, name: b.event.name, startsOn: b.event.startsOn, endsOn: b.event.endsOn,
                externalIDs: [:], createdBy: b.event.createdBy,
                venue: b.venue.map { VenueDTO(id: $0.id, name: $0.name, city: $0.city, region: nil, country: nil, lat: nil, lng: nil,
                                              externalIDs: [:], createdBy: $0.createdBy) },
                lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: b.artist.id, name: b.artist.name, externalIDs: [:],
                                                                       createdBy: b.artist.createdBy))]
            ))
            return ok(b.event.id, eventVersions[b.event.id])
        case let .deleteManualEvent(id):
            guard events.removeValue(forKey: id) != nil else { return ok(nil, nil) }
            for e in entries.values where e.eventID == id {
                entries[e.id] = nil
                tombstone("entry", e.id)
            }
            tombstone("event", id)
            return ok(id, nil)
        case let .upsertEntry(row):
            if var existing = entries[row.id] {
                existing.eventID = row.eventID
                existing.status = row.status
                existing.rating = row.rating
                existing.caption = row.caption
                existing.setsSeen = row.setsSeen
                existing.isPrivate = row.isPrivate
                return ok(row.id, store(existing))
            }
            guard events[row.eventID] != nil else { return MutationResult(id: item.id, status: .rejected, code: "not_found") }
            if var other = entries.values.first(where: { $0.userID == row.userID && $0.eventID == row.eventID }) {
                // Another device logged this show first: fold (non-null fields; attended wins; more private wins).
                if row.status == .attended { other.status = .attended }
                other.rating = row.rating ?? other.rating
                if let c = row.caption, !c.isEmpty { other.caption = c }
                if !row.setsSeen.isEmpty { other.setsSeen = row.setsSeen }
                other.isPrivate = other.isPrivate || row.isPrivate
                return ok(other.id, store(other))
            }
            let fresh = ServerEntry(id: row.id, userID: row.userID, eventID: row.eventID, status: row.status, rating: row.rating,
                                    caption: row.caption, setsSeen: row.setsSeen, isPrivate: row.isPrivate, addedVia: row.addedVia,
                                    createdAt: .now, updatedAt: .now, rowVersion: 0)
            return ok(row.id, store(fresh))
        case let .patchEntry(id, patch):
            guard var e = entries[id] else { return MutationResult(id: item.id, status: .conflict, code: "gone") }
            for f in patch.fields {
                switch f {
                case .status: e.status = patch.status ?? e.status
                case .rating: e.rating = patch.rating
                case .caption: e.caption = patch.caption
                case .isPrivate: e.isPrivate = patch.isPrivate ?? e.isPrivate
                case .setsSeen: e.setsSeen = patch.setsSeen ?? []
                case .eventID: if let ev = patch.eventID { e.eventID = ev }
                }
            }
            return ok(id, store(e))
        case let .deleteEntry(id):
            if entries.removeValue(forKey: id) != nil { tombstone("entry", id) }
            return ok(id, nil)
        case .updateProfile:
            return ok(nil, nil)
        case let .track(row):
            analytics.append(row)
            return ok(nil, nil)
        case let .diagnostic(row):
            diagnostics.append(row)
            return ok(nil, nil)
        case let .upsertEntryPhoto(row):
            // Own entries only (RLS); one row per (entry, cloud identifier).
            guard entries[row.entryID] != nil else { return MutationResult(id: item.id, status: .rejected, code: "not_found") }
            photos.removeAll { $0.entryID == row.entryID && $0.cloudIdentifier == row.cloudIdentifier }
            photos.append(row)
            version += 1
            return ok(row.id, version)
        }
    }

    func pullChanges(since: Int64, limit: Int) async throws -> ChangeSet {
        guard isOnline else { throw BackendError.offline }
        pullCalls += 1
        lastPullSince = since
        if since > 0, since < tombstoneFloor { return ChangeSet(next: 0, resync: true) }

        let referenced = Set(entries.values.map(\.eventID))
        var versions: [Int64] = entries.values.map(\.rowVersion).filter { $0 > since }
        versions += tombstones.map(\.rowVersion).filter { $0 > since }
        versions += eventVersions.filter { referenced.contains($0.key) && $0.value > since }.map(\.value)
        versions.sort()
        guard !versions.isEmpty else {
            lastPullEntryCount = 0
            return ChangeSet(next: since)
        }
        let page = Array(versions.prefix(limit))
        let hi = page.last ?? since
        let more = versions.count > limit

        let pageEntries = entries.values.filter { $0.rowVersion > since && $0.rowVersion <= hi }.sorted { $0.rowVersion < $1.rowVersion }
        var eventIDs = Set(pageEntries.map(\.eventID))
        for (id, v) in eventVersions where referenced.contains(id) && v > since && v <= hi { eventIDs.insert(id) }

        var out = ChangeSet(next: hi, more: more)
        var venueIDs = Set<UUID>(), artistIDs = Set<UUID>()
        for id in eventIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let e = events[id] else { continue }
            if let v = e.venue, venueIDs.insert(v.id).inserted {
                out.venues.append(ChangeSet.VenueChange(id: v.id, name: v.name, city: v.city, region: v.region, country: v.country,
                                                        externalIDs: v.externalIDs?.compacted ?? [:], createdBy: v.createdBy))
            }
            var slots: [ChangeSet.EventChange.Slot] = []
            for slot in e.lineup ?? [] {
                guard let a = slot.artist else { continue }
                if artistIDs.insert(a.id).inserted {
                    out.artists.append(ChangeSet.ArtistChange(id: a.id, name: a.name, externalIDs: a.externalIDs?.compacted ?? [:],
                                                              createdBy: a.createdBy))
                }
                slots.append(ChangeSet.EventChange.Slot(artistID: a.id, billingOrder: slot.billingOrder))
            }
            out.events.append(ChangeSet.EventChange(id: e.id, type: e.type, name: e.name, venueID: e.venue?.id, startsOn: e.startsOn,
                                                    endsOn: e.endsOn, externalIDs: e.externalIDs?.compacted ?? [:],
                                                    createdBy: e.createdBy, rowVersion: eventVersions[id] ?? 0, lineup: slots))
        }
        out.entries = pageEntries.map {
            ChangeSet.EntryChange(id: $0.id, userID: $0.userID, eventID: $0.eventID, status: $0.status, rating: $0.rating,
                                  caption: $0.caption, setsSeen: $0.setsSeen, isPrivate: $0.isPrivate, createdAt: $0.createdAt,
                                  updatedAt: $0.updatedAt, addedVia: $0.addedVia, rowVersion: $0.rowVersion)
        }
        out.tombstones = tombstones.filter { $0.rowVersion > since && $0.rowVersion <= hi }
        lastPullEntryCount = out.entries.count
        return out
    }

    func search(_ query: String, mode: SearchMode) async throws -> SearchPage {
        guard isOnline else { throw BackendError.offline }
        searches.append(query)
        if searchDelay > 0 { try? await Task.sleep(for: .seconds(searchDelay)) }
        let today = ShowDay.today()
        let q = SearchQuery(query, today: today)
        guard q.isSearchable else { return SearchPage(results: []) }
        let docs = cannedResults.map {
            SearchDoc(eventID: $0.eventID, entryID: nil, title: $0.title, eventName: $0.name, lineup: ($0.lineup ?? []).map(\.name),
                      venue: $0.venue?.name, city: $0.venue?.city, day: $0.startsOn, endDay: $0.endsOn)
        }
        let hits = Set(LocalSearchIndex(docs).query(q, today: today, limit: 50).map(\.doc.eventID))
        let results = cannedResults.filter { r in
            guard hits.contains(r.eventID) else { return false }
            switch mode {
            case .upcoming: return r.lastDay >= today
            case .past: return r.lastDay < today
            case .any: return true
            }
        }
        for r in results where events[r.eventID] == nil { putEvent(Self.event(from: r)) }
        return SearchPage(results: results)
    }

    func resolveURL(_ url: URL) async throws -> ResolveURLResult {
        guard isOnline else { throw BackendError.offline }
        resolvedURLs.append(url)
        for r in cannedLink where events[r.eventID] == nil { putEvent(Self.event(from: r)) }
        guard !cannedLink.isEmpty else { return ResolveURLResult(status: "unresolved", reason: "no_match") }
        return ResolveURLResult(status: cannedLink.count == 1 ? "resolved" : "candidates",
                                matches: cannedLink.map { ResolveURLResult.Match(event: $0) })
    }

    /// The server's `/resolve` tuple path in miniature: same day (±1 at 0.6), names compared after
    /// normalising, and the same plausibility rule as `merge.ts isPlausible`.
    func resolve(_ tuples: [ResolveTuple]) async throws -> [[CatalogMatch<CatalogEventDTO>]?] {
        guard isOnline else { throw BackendError.offline }
        guard tuples.count <= 25 else { throw BackendError.rejected("too_many_items") }
        resolveCalls.append(tuples)
        resolveBodies.append(try JSONEncoder().encode(ResolveRequest(tuples: tuples)))
        // Staggered: the nth call takes n × the delay, so the reveal visibly streams (screenshot tour).
        let wait = resolveDelay * (resolveStagger ? Double(resolveCalls.count) : 1)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        let pool = resolveCatalog + cannedResults
        return tuples.map { t in
            let found = pool.compactMap { e -> CatalogMatch<CatalogEventDTO>? in
                let apart = abs(e.startsOn.dayNumber - t.day.dayNumber)
                let inRun = t.day >= e.startsOn && t.day <= e.lastDay
                let dateSim = inRun ? 1.0 : (apart == 1 ? 0.6 : 0)
                guard dateSim > 0 else { return nil }
                let names = ((e.lineup ?? []).map(\.name) + [e.artist?.name, e.name].compactMap { $0 }).map { NameNormalizer.normalize($0) }
                let artistSim = t.artist.map { a in names.map { Similarity.jaroWinkler(NameNormalizer.normalize(a), $0) }.max() ?? 0 }
                let venueSim = t.venue.map { Similarity.jaroWinkler(NameNormalizer.normalize($0), NameNormalizer.normalize(e.venue?.name)) }
                let plausible: Bool
                if let a = artistSim {
                    plausible = a >= 0.85 && (venueSim == nil || venueSim! >= 0.5 || dateSim == 1)
                } else {
                    plausible = (venueSim ?? 0) >= 0.85
                }
                guard plausible else { return nil }
                return CatalogMatch(event: e, eventKey: e.eventID.uuidString, artistSim: artistSim, venueSim: venueSim, dateSim: dateSim)
            }
            for m in found where events[m.event.eventID] == nil { putEvent(Self.event(from: m.event)) }
            return Array(found.prefix(3))
        }
    }

    func setlist(eventID: UUID) async throws -> SetlistDTO {
        guard isOnline else { throw BackendError.offline }
        if let sfid = events[eventID]?.externalIDs?["setlistfm"] ?? nil, let sets = PreviewSeed.setlists[sfid] {
            return SetlistDTO(sets: sets.map { name, songs in
                .init(name: name.isEmpty ? nil : name, encore: name == "Encore",
                      songs: songs.map { .init(name: $0, info: nil, cover: nil) })
            }, url: "https://www.setlist.fm", attribution: "Setlist data from setlist.fm")
        }
        return SetlistDTO(
            sets: [
                .init(name: nil, encore: false, songs: [.init(name: "Opening Song", info: nil, cover: nil),
                                                        .init(name: "The Hit", info: "extended outro", cover: nil)]),
                .init(name: nil, encore: true, songs: [.init(name: "Closer", info: nil, cover: "Someone Else")]),
            ],
            url: "https://www.setlist.fm",
            attribution: "Setlist data from setlist.fm"
        )
    }

    // MARK: - Internals

    private func putEvent(_ e: EventDTO) {
        version += 1
        events[e.id] = e
        eventVersions[e.id] = version
    }

    private func store(_ e: ServerEntry) -> Int64 {
        version += 1
        var e = e
        e.rowVersion = version
        e.updatedAt = .now
        entries[e.id] = e
        return version
    }

    private func tombstone(_ entity: String, _ id: UUID) {
        version += 1
        tombstones.append(ChangeSet.Tombstone(entity: entity, rowID: id, rowVersion: version))
    }

    static func event(from r: CatalogEventDTO) -> EventDTO {
        var acts = (r.lineup ?? []).map { ($0.id, $0.name, $0.billingOrder) }
        if acts.isEmpty, let a = r.artist { acts = [(a.id, a.name, 0)] }
        var ids: [String: String?] = [:]
        if let s = r.setlistfmID { ids["setlistfm"] = s }
        return EventDTO(
            id: r.eventID, type: r.type, name: r.name, startsOn: r.startsOn, endsOn: r.endsOn, externalIDs: ids, createdBy: nil,
            venue: r.venue.map { VenueDTO(id: $0.id, name: $0.name, city: $0.city, region: $0.region, country: $0.country,
                                          lat: nil, lng: nil, externalIDs: nil, createdBy: nil) },
            lineup: acts.map { LineupDTO(billingOrder: $0.2, artist: ArtistDTO(id: $0.0, name: $0.1, externalIDs: nil, createdBy: nil)) }
        )
    }
}
#endif
