import AftieCore
import Foundation
import Observation
import SwiftData

/// The single write path for shows. Every mutation:
///   1. changes SwiftData immediately (UI updates, works offline),
///   2. enqueues a PendingMutation in the same save,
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

    init(userID: UUID, context: ModelContext, backend: Backend, sync: SyncEngine, widget: WidgetBridge) {
        self.userID = userID
        self.context = context
        self.backend = backend
        self.sync = sync
        self.widget = widget
        sync.onLocalDataChanged = { [weak self] in self?.refreshWidget() }
    }

    enum Source: String { case search, manual }

    // MARK: - Add

    /// Add from an Edge Function search result. The catalog row already exists server-side.
    @discardableResult
    func add(_ result: SearchResultDTO, status: EntryStatus) throws -> Entry {
        if let existing = context.entry(forEventID: result.eventID) { return existing }
        let event = context.upsert(result)
        let entry = Entry(userID: userID, event: event, status: Self.coerce(status, start: result.startsOn, end: nil))
        context.insert(entry)
        try enqueue(.upsertEntry(row(for: entry)))
        try enqueue(.track(analytics("show_added", ["status": entry.status.rawValue, "source": Source.search.rawValue])))
        try commit()
        return entry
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
        context.insert(entry)

        try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: venue)))
        try enqueue(.upsertEntry(row(for: entry)))
        try enqueue(.track(analytics("show_added", ["status": entry.status.rawValue, "source": Source.manual.rawValue])))
        try commit()
        return entry
    }

    // MARK: - Edit

    func updateRecap(_ entry: Entry, rating: Int?, caption: String?) throws {
        var fields: [String] = []
        if entry.rating != rating { fields.append("rating"); entry.rating = rating }
        let caption = caption?.trimmed.nilIfEmpty
        if entry.caption != caption { fields.append("caption"); entry.caption = caption }
        guard !fields.isEmpty else { return }
        entry.updatedAt = .now
        try enqueueEntryUpsert(entry)
        try enqueue(.track(analytics("entry_edited", ["fields": fields.joined(separator: ",")])))
        try commit()
    }

    /// Edit the 4 manual fields. Only for private (manually entered) events — shared catalog
    /// events come from setlist.fm and are read-only.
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
        entry.status = newStatus
        entry.updatedAt = .now

        try enqueue(.upsertManualEvent(bundle(for: event, artist: artist, venue: event.venue)))
        try enqueueEntryUpsert(entry)
        try enqueue(.track(analytics("entry_edited", ["fields": "event"])))
        try commit()
    }

    // MARK: - Delete

    func delete(_ entry: Entry) throws {
        dropPendingUpserts(for: entry.id)
        if let event = entry.event, event.isPrivate {
            try enqueue(.deleteManualEvent(eventID: event.id)) // cascades server-side
            context.delete(entry)
            context.delete(event)
        } else {
            try enqueue(.deleteEntry(id: entry.id))
            context.delete(entry)
        }
        try commit()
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
            try? enqueueEntryUpsert(entry)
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

    func refreshWidget() {
        widget.publish(from: context)
    }

    // MARK: - Reads that need the network

    func search(_ query: String, status: EntryStatus) async throws -> [SearchResultDTO] {
        try await backend.search(query, mode: status == .going ? .upcoming : .past)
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
            case .notEditable: "This show comes from setlist.fm and can't be edited."
            }
        }
    }

    /// You can't be "going" to something that already happened (and vice versa for a future
    /// date marked attended — we keep the user's choice there; they may be logging a festival day).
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
        EntryRow(id: entry.id, userID: entry.userID, eventID: entry.event!.id, status: entry.status, rating: entry.rating,
                 caption: entry.caption, setsSeen: entry.setsSeen, isPrivate: entry.isPrivate)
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

    /// Coalesce: only the latest state of an entry needs to be sent.
    private func enqueueEntryUpsert(_ entry: Entry) throws {
        dropPendingUpserts(for: entry.id)
        try enqueue(.upsertEntry(row(for: entry)))
    }

    private func dropPendingUpserts(for entryID: UUID) {
        let kind = "upsertEntry"
        let target: UUID? = entryID
        let stale = (try? context.fetch(FetchDescriptor<PendingMutation>(
            predicate: #Predicate { $0.entryID == target && $0.kind == kind }
        ))) ?? []
        for m in stale { context.delete(m) }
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
