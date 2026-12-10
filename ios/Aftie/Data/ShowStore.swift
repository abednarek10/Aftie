import AftieCore
import AftieIngest
import Foundation
import Observation
import SwiftData

/// The single write path for shows. Every change:
///   1. changes SwiftData immediately (UI updates, works offline),
///   2. enqueues a PendingMutation in the same save (field-level patches, coalesced),
///   3. refreshes the widget snapshot,
///   4. kicks a sync.
@MainActor
@Observable
final class ShowStore {
    let userID: UUID
    let sync: SyncEngine
    private let context: ModelContext
    private let backend: Backend
    private let widget: WidgetBridge

    /// The last removal, while "Removed. Undo" is on screen.
    private(set) var lastRemoval: Removal?
    @ObservationIgnored private var stampsSinceEviction = 0

    init(userID: UUID, context: ModelContext, backend: Backend, sync: SyncEngine, widget: WidgetBridge) {
        self.userID = userID
        self.context = context
        self.backend = backend
        self.sync = sync
        self.widget = widget
        sync.onLocalDataChanged = { [weak self] in self?.refreshWidget() }
    }

    /// How a show got here: the server's `entry_origin` (a pasted link is `link`, not `share`).
    enum Source: String { case search, manual, link, photos, calendar }

    // MARK: - Add

    /// Add from a catalog result (search or a pasted link). The catalog row already exists server-side.
    /// The date decides the status: a show that has ended is in the archive, anything else is upcoming.
    @discardableResult
    func add(_ result: CatalogEventDTO, source: Source = .search) throws -> Entry {
        if let existing = context.entry(forEventID: result.eventID) { return existing }
        let event = context.upsert(result, seen: .now)
        let entry = Entry(userID: userID, event: event, status: Self.status(start: result.startsOn, end: result.endsOn))
        entry.addedViaRaw = source.rawValue
        context.insert(entry)
        try enqueue(.upsertEntry(row(for: entry)))
        try enqueue(.track(analytics("show_added", ["status": entry.status.rawValue, "source": source.rawValue])))
        try commit()
        return entry
    }

    /// Add a catalog show the phone already knows (a local search hit with no fresh server result).
    @discardableResult
    func addKnownEvent(_ eventID: UUID) throws -> Entry? {
        if let existing = context.entry(forEventID: eventID) { return existing }
        guard let event = context.liveEvent(id: eventID), !event.isPrivate else { return nil }
        let entry = Entry(userID: userID, event: event, status: Self.status(start: event.start, end: event.end))
        entry.addedViaRaw = Source.search.rawValue
        context.insert(entry)
        try enqueue(.upsertEntry(row(for: entry)))
        try enqueue(.track(analytics("show_added", ["status": entry.status.rawValue, "source": Source.search.rawValue])))
        try commit()
        return entry
    }

    /// Stage 1 signature: `status` is a hint only; the date decides.
    @discardableResult
    func add(_ result: CatalogEventDTO, status: EntryStatus) throws -> Entry {
        try add(result, source: .search)
    }

    /// Manual fallback: artist (or festival), venue, city, date. Creates private catalog rows.
    @discardableResult
    func addManual(title: String, venueName: String?, city: String?, date: ShowDay, status: EntryStatus) throws -> Entry {
        let name = title.trimmed
        guard !name.isEmpty else { throw StoreError.missingTitle }
        let type: EventType = Self.looksLikeFestival(name) ? .festival : .show

        let artist = Artist(name: name, isPrivate: true)
        context.insert(artist)
        let venue = venueName?.trimmed.nilIfEmpty.map { Venue(name: $0, city: city?.trimmed.nilIfEmpty, isPrivate: true) }
        if let venue { context.insert(venue) }
        let event = LiveEvent(type: type, name: name, venue: venue, startsOn: date, endsOn: nil, isPrivate: true)
        context.insert(event)
        event.lineup = [LineupSlot(event: event, artist: artist, billingOrder: 0)]

        let entry = Entry(userID: userID, event: event, status: Self.coerce(status, start: date, end: nil))
        entry.addedViaRaw = Source.manual.rawValue
        context.insert(entry)

        try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: venue)))
        try enqueue(.upsertEntry(row(for: entry)))
        try enqueue(.track(analytics("show_added", ["status": entry.status.rawValue, "source": Source.manual.rawValue])))
        try commit()
        return entry
    }

    // MARK: - Keep what a scan found (Find my shows)

    /// One show from the reveal: a catalog match, or (no match) the night as a private show.
    struct KeptShow {
        var match: CatalogEventDTO?
        var title: String
        var venue: String?
        var city: String?
        var day: ShowDay
        var endDay: ShowDay?
        var source: Source
        /// `PHAsset.localIdentifier`s of the night's photos, oldest first (local only).
        var photoIDs: [String] = []
    }

    /// Photos attached per show: a few, evenly spaced through the night (DESIGN §3.4).
    static let photosPerShow = 3

    /// "Keep all N": every kept show in one save, each with its outbox rows, and one analytics event for
    /// the batch. Photos go along as opaque cloud identifiers only (D12); a photo without one stays on
    /// this phone. Shows already in the archive are skipped. Returns the new entries.
    @discardableResult
    func keepScanned(_ shows: [KeptShow], cloudIdentifiers: [String: String] = [:]) throws -> [Entry] {
        var added: [Entry] = []
        var photoRows: [EntryPhotoRow] = []
        var seenEvents = Set<UUID>()
        let now = Date.now
        for show in shows {
            let entry: Entry
            if let match = show.match {
                guard seenEvents.insert(match.eventID).inserted, context.entry(forEventID: match.eventID) == nil else { continue }
                let event = context.upsert(match, seen: now)
                entry = Entry(userID: userID, event: event, status: Self.status(start: match.startsOn, end: match.endsOn))
                entry.addedViaRaw = show.source.rawValue
                context.insert(entry)
                try enqueue(.upsertEntry(row(for: entry)))
            } else {
                let name = show.title.trimmed
                guard !name.isEmpty else { continue }
                let artist = Artist(name: name, isPrivate: true)
                context.insert(artist)
                let venue = show.venue?.trimmed.nilIfEmpty.map { Venue(name: $0, city: show.city?.trimmed.nilIfEmpty, isPrivate: true) }
                if let venue { context.insert(venue) }
                let event = LiveEvent(type: Self.looksLikeFestival(name) || show.endDay != nil ? .festival : .show, name: name,
                                      venue: venue, startsOn: show.day, endsOn: show.endDay, isPrivate: true)
                context.insert(event)
                event.lineup = [LineupSlot(event: event, artist: artist, billingOrder: 0)]
                entry = Entry(userID: userID, event: event, status: Self.status(start: show.day, end: show.endDay))
                entry.addedViaRaw = show.source.rawValue
                context.insert(entry)
                try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: venue)))
                try enqueue(.upsertEntry(row(for: entry)))
            }
            for (position, local) in Self.evenlySpaced(show.photoIDs, count: Self.photosPerShow).enumerated() {
                let cloud = cloudIdentifiers[local]
                let photo = EntryPhoto(entryID: entry.id, localIdentifier: local, cloudIdentifier: cloud, position: position)
                context.insert(photo)
                if let cloud {
                    photoRows.append(EntryPhotoRow(id: photo.id, entryID: entry.id, cloudIdentifier: cloud, position: position))
                }
            }
            added.append(entry)
        }
        guard !added.isEmpty else { return [] }
        // Photos queue after every show they hang on (the outbox is FIFO by `createdAt`), so a batch never
        // carries a photo ahead of its entry.
        let after = Date.now.addingTimeInterval(0.001)
        for row in photoRows { context.insert(try PendingMutation(mutation: .upsertEntryPhoto(row), createdAt: after)) }
        try enqueue(.track(analytics("onboarding_shows_added", ["count": IngestAnalytics.bucket(added.count)])))
        try commit()
        return added
    }

    /// Up to `count` items spread evenly from first to last (the first and last of the night included).
    static func evenlySpaced<T>(_ items: [T], count: Int) -> [T] {
        guard items.count > count, count > 1 else { return Array(items.prefix(count)) }
        let step = Double(items.count - 1) / Double(count - 1)
        return (0..<count).map { items[Int((Double($0) * step).rounded())] }
    }

    func photos(for entryID: UUID) -> [EntryPhoto] {
        (try? context.fetch(FetchDescriptor<EntryPhoto>(predicate: #Predicate { $0.entryID == entryID },
                                                        sortBy: [SortDescriptor(\.position)]))) ?? []
    }

    /// "Not a show": remembered as a hash, never suggested again.
    func dismissSuggestion(key: String) {
        guard context.first(#Predicate<IngestDismissal> { $0.key == key }) == nil else { return }
        context.insert(IngestDismissal(key: key))
        try? context.save()
    }

    func dismissedSuggestionKeys() -> Set<String> {
        Set(((try? context.fetch(FetchDescriptor<IngestDismissal>())) ?? []).map(\.key))
    }

    /// The archive as the scan's deduper sees it.
    func existingShows() -> [ExistingShow] {
        ((try? context.fetch(FetchDescriptor<Entry>())) ?? []).map { e in
            ExistingShow(entryID: e.id.uuidString, eventKey: (e.eventID ?? e.event?.id)?.uuidString, day: e.start, endDay: e.end,
                         venue: e.event?.venue?.name, headliner: e.event?.headliner?.name ?? e.event?.name,
                         externalRefs: e.event?.externalIDs ?? [:])
        }
    }

    /// Normalised names of every artist in the archive (the calendar classifier's "known artists").
    func knownArtistNames() -> Set<String> {
        Set(((try? context.fetch(FetchDescriptor<Artist>())) ?? []).map { NameNormalizer.normalize($0.name) }.filter { !$0.isEmpty })
    }

    // MARK: - Edit

    func updateRecap(_ entry: Entry, rating: Int?, caption: String?) throws {
        var fields: Set<EntryField> = []
        let rating = rating.map { min(max($0, RatingScale.stored.lowerBound), RatingScale.stored.upperBound) }
        if entry.rating != rating { fields.insert(.rating); entry.rating = rating }
        let caption = caption?.trimmed.nilIfEmpty
        if entry.caption != caption { fields.insert(.caption); entry.caption = caption }
        guard !fields.isEmpty else { return }
        entry.updatedAt = .now
        try enqueuePatch(entry, fields)
        try enqueue(.track(analytics("entry_edited", ["fields": fields.map(\.rawValue).sorted().joined(separator: ",")])))
        try commit()
    }

    /// One tap on a meter (Still ringing, the Show's recap panel): only the rating changes.
    func rate(_ entry: Entry, _ rating: Int?) throws {
        try updateRecap(entry, rating: rating, caption: entry.caption)
    }

    /// Edit the 4 manual fields. Only for private (manually entered) events: shared catalog events
    /// are read-only.
    func updateManualEvent(_ entry: Entry, title: String, venueName: String?, city: String?, date: ShowDay) throws {
        guard let event = entry.event, event.isPrivate else { throw StoreError.notEditable }
        let name = title.trimmed
        guard !name.isEmpty else { throw StoreError.missingTitle }

        event.name = name
        event.typeRaw = (Self.looksLikeFestival(name) ? EventType.festival : .show).rawValue
        event.startsOn = date.iso
        let artist = event.headliner ?? {
            let a = Artist(name: name, isPrivate: true)
            context.insert(a)
            event.lineup = [LineupSlot(event: event, artist: a, billingOrder: 0)]
            return a
        }()
        artist.name = name

        if let vName = venueName?.trimmed.nilIfEmpty {
            let venue = (event.venue?.isPrivate == true ? event.venue : nil) ?? {
                let v = Venue(name: vName, isPrivate: true)
                context.insert(v)
                return v
            }()
            venue.name = vName
            venue.city = city?.trimmed.nilIfEmpty
            event.venue = venue
        } else {
            event.venue = nil
        }

        entry.syncDenormalizedDates()
        let newStatus = Self.coerce(entry.status, start: date, end: nil, allowDemotion: true)
        let statusChanged = newStatus != entry.status
        entry.status = newStatus
        entry.updatedAt = .now

        try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: event.venue)))
        if statusChanged { try enqueuePatch(entry, [.status]) }
        try enqueue(.track(analytics("entry_edited", ["fields": "event"])))
        try commit()
    }

    // MARK: - Remove (undo instead of confirm)

    struct Removal: Equatable, Identifiable {
        let id = UUID()
        let entryID: UUID
        let title: String
        let eventID: UUID
        let eventIsPrivate: Bool
        let status: EntryStatus
        let rating: Int?
        let caption: String?
        let setsSeen: [UUID]
        let isPrivate: Bool
        let createdAt: Date
        let rowVersion: Int64
        let addedVia: String?
        /// The held delete in the outbox, if one was needed.
        let pendingDeleteID: UUID?
    }

    /// Removes a show at once and holds the server delete for `UndoToast.lifetime` seconds (DESIGN §3.11).
    /// The hold is in the outbox, so it survives the app being killed during the window.
    func remove(_ entry: Entry, undoWindow: TimeInterval = 6) throws {
        flushRemovals(kick: false)
        guard let event = entry.event else { return }
        let held = try enqueueRemoval(entry, notBefore: Date.now.addingTimeInterval(undoWindow))
        let removal = Removal(entryID: entry.id, title: entry.title, eventID: event.id, eventIsPrivate: event.isPrivate,
                              status: entry.status, rating: entry.rating, caption: entry.caption, setsSeen: entry.setsSeen,
                              isPrivate: entry.isPrivate, createdAt: entry.createdAt, rowVersion: entry.rowVersion,
                              addedVia: entry.addedViaRaw, pendingDeleteID: held)
        context.delete(entry) // a private event stays local until the window closes, so undo can restore it
        try commit()
        lastRemoval = removal
        let id = removal.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(undoWindow))
            guard let self, self.lastRemoval?.id == id else { return }
            self.flushRemovals(kick: true)
        }
    }

    /// Brings the last removed show back exactly as it was.
    func undoRemoval() throws {
        guard let r = lastRemoval else { return }
        lastRemoval = nil
        if let pid = r.pendingDeleteID, !sync.isInFlight(pid),
           let row = context.first(#Predicate<PendingMutation> { $0.id == pid }) {
            context.delete(row)
        }
        guard let event = context.liveEvent(id: r.eventID), context.entry(id: r.entryID) == nil else { try commit(); return }
        let entry = Entry(id: r.entryID, userID: userID, event: event, status: r.status, rating: r.rating, caption: r.caption,
                          setsSeen: r.setsSeen, isPrivate: r.isPrivate, createdAt: r.createdAt, updatedAt: .now)
        entry.rowVersion = r.rowVersion
        entry.addedViaRaw = r.addedVia
        context.insert(entry)
        // Re-send the whole show: whatever the removal dropped from the outbox, this converges.
        if r.eventIsPrivate, let artist = event.headliner {
            try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: event.venue)))
        }
        try enqueue(.upsertEntry(row(for: entry)))
        try commit()
    }

    /// Ends the undo window now (toast expired, or the app went to the background): held deletes are
    /// released and a private event with no show left is dropped locally.
    func flushRemovals(kick: Bool = true) {
        let held = (try? context.fetch(FetchDescriptor<PendingMutation>(predicate: #Predicate { $0.notBefore != nil }))) ?? []
        for row in held { row.notBefore = nil }
        let removalTracked = lastRemoval != nil
        if let r = lastRemoval { try? enqueue(.track(analytics("entry_removed", ["origin": r.addedVia ?? "unknown"]))) }
        if let r = lastRemoval, r.eventIsPrivate, let ev = context.liveEvent(id: r.eventID), context.entry(forEventID: ev.id) == nil {
            context.delete(ev)
        }
        if let r = lastRemoval, context.entry(id: r.entryID) == nil {
            for p in photos(for: r.entryID) { context.delete(p) } // the server cascades its rows
        }
        lastRemoval = nil
        guard !held.isEmpty || kick || removalTracked else { return }
        try? context.save()
        if kick { sync.kick() }
    }

    /// Immediate delete with no undo window (edit flows, tests).
    func delete(_ entry: Entry) throws {
        let event = entry.event
        _ = try enqueueRemoval(entry, notBefore: nil)
        try enqueue(.track(analytics("entry_removed", ["origin": entry.addedViaRaw ?? "unknown"])))
        for p in photos(for: entry.id) { context.delete(p) }
        context.delete(entry)
        if let event, event.isPrivate { context.delete(event) }
        try commit()
    }

    /// Queues what the server needs to forget this show and returns the outbox row id, or nil when the
    /// server never heard of it (its insert hadn't been sent: both are dropped, nothing is sent).
    private func enqueueRemoval(_ entry: Entry, notBefore: Date?) throws -> UUID? {
        let pending = pendingRows(entryID: entry.id).filter { !sync.isInFlight($0.id) }
        let insertUnsent = pending.contains { $0.kind == "upsertEntry" }
        for p in pending { context.delete(p) }

        let mutation: Mutation?
        if let event = entry.event, event.isPrivate {
            let bundles = pendingManualEventRows(eventID: event.id).filter { !sync.isInFlight($0.id) }
            if insertUnsent, !bundles.isEmpty {
                for b in bundles { context.delete(b) }
                mutation = nil
            } else {
                mutation = .deleteManualEvent(eventID: event.id) // cascades to the entry server-side
            }
        } else {
            mutation = insertUnsent ? nil : .deleteEntry(id: entry.id)
        }
        guard let mutation else { return nil }
        let row = try PendingMutation(mutation: mutation, notBefore: notBefore)
        // Keep the entry dirty while the delete waits, so a pull can't bring it back.
        row.entryID = entry.id
        row.fieldsMask = "*"
        context.insert(row)
        return row.id
    }

    // MARK: - Lifecycle

    /// going → attended the day after the show ends. Runs on launch, foreground and in the
    /// daily background refresh. Returns how many shows flipped.
    @discardableResult
    func promoteFinishedShows(today: ShowDay = .today()) -> Int {
        let going = (try? context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.statusRaw == "going" }))) ?? []
        var flipped = 0
        for entry in going where ShowLifecycle.shouldPromote(status: entry.status, start: entry.start, end: entry.end, today: today) {
            entry.status = .attended
            entry.updatedAt = .now
            try? enqueuePatch(entry, [.status])
            flipped += 1
        }
        if flipped > 0 { try? commit() } else { refreshWidget() }
        return flipped
    }

    // MARK: - Profile / analytics

    func setDisplayNameIfProvided(_ name: String?) {
        guard let name = name?.trimmed.nilIfEmpty else { return }
        try? enqueue(.updateProfile(ProfileRow(id: userID, displayName: String(name.prefix(80)))))
        try? commit()
    }

    func track(_ name: String, _ properties: [String: String] = [:]) {
        try? enqueue(.track(analytics(name, properties)))
        try? commit()
    }

    /// Queue MetricKit diagnostics. They ride the outbox like everything else, but carry no user id.
    func fileDiagnostics(_ rows: [DiagnosticRow]) {
        guard !rows.isEmpty else { return }
        for row in rows { try? enqueue(.diagnostic(row)) }
        try? commit()
    }

    func entry(forEventID id: UUID) -> Entry? { context.entry(forEventID: id) }

    func entry(id: UUID) -> Entry? { context.entry(id: id) }

    /// Show #N: the position among attended shows, oldest first.
    func showNumber(for entry: Entry) -> Int? {
        guard entry.status == .attended else { return nil }
        let d = FetchDescriptor<Entry>(predicate: #Predicate { $0.statusRaw == "attended" },
                                       sortBy: [SortDescriptor(\.startsOn), SortDescriptor(\.createdAt)])
        let ids = ((try? context.fetch(d)) ?? []).map(\.id)
        return ids.firstIndex(of: entry.id).map { $0 + 1 }
    }

    func attendedCount() -> Int {
        (try? context.fetchCount(FetchDescriptor<Entry>(predicate: #Predicate { $0.statusRaw == "attended" }))) ?? 0
    }

    /// The next upcoming show after today, for "Next up" lines.
    func nextUpcoming(today: ShowDay = .today()) -> Entry? {
        let iso = today.iso
        var d = FetchDescriptor<Entry>(predicate: #Predicate { $0.statusRaw == "going" && $0.startsOn >= iso },
                                       sortBy: [SortDescriptor(\.startsOn)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    func refreshWidget() {
        widget.publish(from: context)
    }

    // MARK: - Reads that need the network

    /// Stage 1 signature.
    func search(_ query: String, status: EntryStatus) async throws -> [CatalogEventDTO] {
        try await backend.search(query, mode: status == .going ? .upcoming : .past).results
    }

    /// One field, upcoming and past together (the date decides). Results are stamped into the local
    /// catalog so the on-device index finds them next time, offline included.
    func searchRemote(_ query: String) async throws -> SearchPage {
        let page = try await backend.search(query, mode: .any)
        stampSeen(page.results)
        return page
    }

    /// A pasted ticket link: stripped to the event page on the device, resolved by the server.
    func resolveLink(_ url: URL) async throws -> [CatalogEventDTO] {
        guard let clean = PastedLink.sanitize(url) else { return [] }
        let result = try await backend.resolveURL(clean)
        stampSeen(result.events)
        return result.events
    }

    func searchCorpus() async -> [SearchDoc] {
        await sync.searchCorpus()
    }

    private func stampSeen(_ results: [CatalogEventDTO]) {
        guard !results.isEmpty else { return }
        let now = Date.now
        for r in results { context.upsert(r, seen: now) }
        stampsSinceEviction += 1
        if stampsSinceEviction >= 25 {
            stampsSinceEviction = 0
            SearchCorpus.evict(in: context)
        }
        try? context.save()
    }

    /// Cached setlist if we have one; otherwise fetch (via the Edge Function) and cache it.
    func setlist(for event: LiveEvent, forceRefresh: Bool = false) async throws -> SetlistDTO? {
        if !forceRefresh, let cached = cachedSetlist(eventID: event.id) { return cached }
        guard event.setlistFMID != nil else { return nil }
        let fresh = try await backend.setlist(eventID: event.id)
        storeSetlist(fresh, eventID: event.id)
        return fresh
    }

    // MARK: - Setlist cache

    func cachedSetlist(eventID: UUID) -> SetlistDTO? {
        context.first(#Predicate<CachedSetlist> { $0.eventID == eventID })
            .flatMap { try? JSONDecoder().decode(SetlistDTO.self, from: $0.payload) }
    }

    func storeSetlist(_ setlist: SetlistDTO, eventID: UUID) {
        guard let data = try? JSONEncoder().encode(setlist) else { return }
        if let existing = context.first(#Predicate<CachedSetlist> { $0.eventID == eventID }) {
            existing.payload = data
            existing.fetchedAt = .now
        } else {
            context.insert(CachedSetlist(eventID: eventID, payload: data))
        }
        try? context.save()
    }

    // MARK: - Internals

    enum StoreError: LocalizedError {
        case missingTitle, notEditable
        var errorDescription: String? {
            switch self {
            case .missingTitle: "Who are you seeing?"
            case .notEditable: "This show comes from the catalog and can't be edited."
            }
        }
    }

    /// The date decides: a show is in the archive from the day after it ends.
    static func status(start: ShowDay, end: ShowDay?, today: ShowDay = .today()) -> EntryStatus {
        today > (end ?? start) ? .attended : .going
    }

    /// You can't be "going" to something that already happened (and vice versa for a future
    /// date marked attended: we keep the user's choice there; they may be logging a festival day).
    static func coerce(_ status: EntryStatus, start: ShowDay, end: ShowDay?, today: ShowDay = .today(), allowDemotion: Bool = false) -> EntryStatus {
        if status == .going, today > (end ?? start) { return .attended }
        if allowDemotion, status == .attended, start > today { return .going }
        return status
    }

    static func looksLikeFestival(_ name: String) -> Bool {
        name.range(of: #"\b(fest|festival|weekend|open air)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || name.lowercased().hasSuffix("fest")
    }

    private func row(for entry: Entry) -> EntryRow {
        EntryRow(id: entry.id, userID: entry.userID, eventID: entry.event?.id ?? entry.eventID ?? UUID(), status: entry.status,
                 rating: entry.rating, caption: entry.caption, setsSeen: entry.setsSeen, isPrivate: entry.isPrivate,
                 addedVia: entry.addedViaRaw)
    }

    private func bundle(for event: LiveEvent, artist: Artist, venue: Venue?) -> ManualEventBundle {
        ManualEventBundle(
            venue: venue.map { VenueRow(id: $0.id, name: $0.name, city: $0.city, createdBy: userID) },
            artist: ArtistRow(id: artist.id, name: artist.name, createdBy: userID),
            event: EventRow(id: event.id, type: event.type, name: event.name, venueID: venue?.id, startsOn: event.start,
                            endsOn: event.end, createdBy: userID)
        )
    }

    private func analytics(_ name: String, _ props: [String: String]) -> AnalyticsRow {
        AnalyticsRow(userID: userID, name: name, properties: props, occurredAt: .now)
    }

    private func enqueue(_ m: Mutation) throws {
        context.insert(try PendingMutation(mutation: m))
    }

    /// Coalescing (ARCHITECTURE §5.2): a patch folds into an unsent insert of the same entry, or into
    /// its unsent patch (field union, latest values). Rows already on the wire are never touched.
    private func enqueuePatch(_ entry: Entry, _ fields: Set<EntryField>) throws {
        let full = row(for: entry)
        let open = pendingRows(entryID: entry.id).filter { !sync.isInFlight($0.id) && $0.notBefore == nil }
        if let insert = open.last(where: { $0.kind == "upsertEntry" }) {
            try insert.replace(with: .upsertEntry(full))
            return
        }
        if let patch = open.last(where: { $0.kind == "patchEntry" }), case let .patchEntry(_, old)? = patch.mutation {
            try patch.replace(with: .patchEntry(id: entry.id, fields: EntryPatch(fields: old.fields.union(fields), from: full)))
            return
        }
        try enqueue(.patchEntry(id: entry.id, fields: EntryPatch(fields: fields, from: full)))
    }

    private func pendingRows(entryID: UUID) -> [PendingMutation] {
        let target: UUID? = entryID
        return (try? context.fetch(FetchDescriptor<PendingMutation>(
            predicate: #Predicate { $0.entryID == target },
            sortBy: [SortDescriptor(\.createdAt)]
        ))) ?? []
    }

    private func pendingManualEventRows(eventID: UUID) -> [PendingMutation] {
        let kind = "upsertManualEvent"
        let rows = (try? context.fetch(FetchDescriptor<PendingMutation>(predicate: #Predicate { $0.kind == kind }))) ?? []
        return rows.filter {
            if case let .upsertManualEvent(b)? = $0.mutation { return b.event.id == eventID }
            return false
        }
    }

    private func commit() throws {
        try context.save()
        sync.refreshPendingCount()
        refreshWidget()
        sync.kick()
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
