import AftieCore
import Foundation
import SwiftData

/// Upsert helpers that map server rows into the local SwiftData mirror. Not actor-bound: they run in
/// whatever isolation owns the context (the main actor for user writes, `BackgroundStore` for big merges).
extension ModelContext {
    func first<T: PersistentModel>(_ predicate: Predicate<T>) -> T? {
        var d = FetchDescriptor<T>(predicate: predicate)
        d.fetchLimit = 1
        return (try? fetch(d))?.first
    }

    func entry(id: UUID) -> Entry? { first(#Predicate<Entry> { $0.id == id }) }
    func liveEvent(id: UUID) -> LiveEvent? { first(#Predicate<LiveEvent> { $0.id == id }) }
    func venue(id: UUID) -> Venue? { first(#Predicate<Venue> { $0.id == id }) }
    func artist(id: UUID) -> Artist? { first(#Predicate<Artist> { $0.id == id }) }

    /// By the denormalised `Entry.eventID` (no relationship predicate, ARCHITECTURE §2.2), falling back
    /// to the relationship for rows a migration hasn't stamped yet.
    func entry(forEventID eventID: UUID) -> Entry? {
        let target: UUID? = eventID
        if let hit = first(#Predicate<Entry> { $0.eventID == target }) { return hit }
        var d = FetchDescriptor<Entry>(predicate: #Predicate { $0.eventID == nil })
        d.fetchLimit = 5_000
        return (try? fetch(d))?.first { $0.event?.id == eventID }
    }

    /// Stamps `Entry.eventID` on rows that predate it (Stage 1 stores, migrated lightweight).
    func backfillEntryEventIDs() {
        let missing = (try? fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.eventID == nil }))) ?? []
        for e in missing { e.eventID = e.event?.id }
    }

    // MARK: Sync v2 rows

    @discardableResult
    func upsert(_ row: ChangeSet.VenueChange, lookup: MergeLookup? = nil) -> Venue {
        let v = (lookup.map { $0.venue(row.id, in: self) } ?? venue(id: row.id)) ?? {
            let v = Venue(id: row.id, name: row.name, isPrivate: row.createdBy != nil)
            insert(v)
            return v
        }()
        lookup?.venues[row.id] = v
        v.name = row.name
        v.city = row.city
        v.region = row.region
        v.country = row.country
        v.lat = row.lat
        v.lng = row.lng
        v.externalIDs = row.externalIDs
        v.isPrivate = row.createdBy != nil
        v.timezone = row.timezone
        v.rowVersion = max(v.rowVersion, row.rowVersion)
        return v
    }

    @discardableResult
    func upsert(_ row: ChangeSet.ArtistChange, lookup: MergeLookup? = nil) -> Artist {
        let a = (lookup.map { $0.artist(row.id, in: self) } ?? artist(id: row.id)) ?? {
            let a = Artist(id: row.id, name: row.name, isPrivate: row.createdBy != nil)
            insert(a)
            return a
        }()
        lookup?.artists[row.id] = a
        a.name = row.name
        a.externalIDs = row.externalIDs
        a.isPrivate = row.createdBy != nil
        a.rowVersion = max(a.rowVersion, row.rowVersion)
        return a
    }

    @discardableResult
    func upsert(_ row: ChangeSet.EventChange, lookup: MergeLookup? = nil) -> LiveEvent {
        let venue = row.venueID.flatMap { id in lookup.map { $0.venue(id, in: self) } ?? self.venue(id: id) }
        let e = (lookup.map { $0.event(row.id, in: self) } ?? liveEvent(id: row.id)) ?? {
            let e = LiveEvent(id: row.id, type: row.type, name: row.name, venue: venue, startsOn: row.startsOn, endsOn: row.endsOn,
                              isPrivate: row.createdBy != nil)
            insert(e)
            return e
        }()
        lookup?.events[row.id] = e
        e.typeRaw = row.type.rawValue
        e.name = row.name
        if row.venueID == nil || venue != nil { e.venue = venue }
        e.startsOn = row.startsOn.iso
        e.endsOn = row.endsOn?.iso
        e.externalIDs = row.externalIDs
        e.isPrivate = row.createdBy != nil
        e.startsAt = row.startsAt
        e.doorsAt = row.doorsAt
        e.statusRaw = row.status
        e.ticketURL = row.ticketURL
        e.rowVersion = max(e.rowVersion, row.rowVersion)
        if let slots = row.lineup {
            setLineup(e, slots.compactMap { slot in
                (lookup.map { $0.artist(slot.artistID, in: self) } ?? artist(id: slot.artistID)).map { ($0, slot.billingOrder) }
            })
        }
        return e
    }

    /// Replaces the lineup only when it actually changed (no churn on every pull).
    func setLineup(_ e: LiveEvent, _ desired: [(Artist, Int)]) {
        let currentKey = e.lineup.sorted { $0.billingOrder < $1.billingOrder }.map { "\($0.artist?.id.uuidString ?? "-")#\($0.billingOrder)" }
        let desiredKey = desired.sorted { $0.1 < $1.1 }.map { "\($0.0.id.uuidString)#\($0.1)" }
        guard currentKey != desiredKey else { return }
        for slot in e.lineup { delete(slot) }
        e.lineup = desired.map { LineupSlot(event: e, artist: $0.0, billingOrder: $0.1) }
    }

    // MARK: Stage 1 shapes (seeds, previews)

    @discardableResult
    func upsert(_ dto: VenueDTO) -> Venue {
        upsert(ChangeSet.VenueChange(id: dto.id, name: dto.name, city: dto.city, region: dto.region, country: dto.country, lat: dto.lat,
                                     lng: dto.lng, externalIDs: dto.externalIDs?.compacted ?? [:], createdBy: dto.createdBy))
    }

    @discardableResult
    func upsert(_ dto: ArtistDTO) -> Artist {
        upsert(ChangeSet.ArtistChange(id: dto.id, name: dto.name, externalIDs: dto.externalIDs?.compacted ?? [:], createdBy: dto.createdBy))
    }

    @discardableResult
    func upsert(_ dto: EventDTO) -> LiveEvent {
        if let v = dto.venue { upsert(v) }
        var slots: [ChangeSet.EventChange.Slot]?
        if let lineup = dto.lineup {
            slots = lineup.compactMap { slot in
                slot.artist.map { ChangeSet.EventChange.Slot(artistID: upsert($0).id, billingOrder: slot.billingOrder) }
            }
        }
        return upsert(ChangeSet.EventChange(id: dto.id, type: dto.type, name: dto.name, venueID: dto.venue?.id, startsOn: dto.startsOn,
                                            endsOn: dto.endsOn, externalIDs: dto.externalIDs?.compacted ?? [:],
                                            createdBy: dto.createdBy, lineup: slots))
    }

    // MARK: Search results

    /// Upsert a shared-catalog show from a search or resolve result (ids are canonical, no network).
    /// `seen` stamps it into the on-device search corpus.
    @discardableResult
    func upsert(_ r: CatalogEventDTO, seen: Date? = nil) -> LiveEvent {
        if let v = r.venue {
            upsert(ChangeSet.VenueChange(id: v.id, name: v.name, city: v.city, region: v.region, country: v.country,
                                         createdBy: nil, timezone: v.timezone))
        }
        var acts: [(UUID, String, Int)] = (r.lineup ?? []).map { ($0.id, $0.name, $0.billingOrder) }
        if acts.isEmpty, let a = r.artist { acts = [(a.id, a.name, 0)] }
        var slots: [ChangeSet.EventChange.Slot] = []
        for act in acts {
            upsert(ChangeSet.ArtistChange(id: act.0, name: act.1, createdBy: nil))
            slots.append(ChangeSet.EventChange.Slot(artistID: act.0, billingOrder: act.2))
        }
        var ids: [String: String] = [:]
        if let s = r.setlistfmID { ids["setlistfm"] = s }
        if let t = r.ticketmasterID { ids["ticketmaster"] = t }
        let existing = liveEvent(id: r.eventID)
        let e = upsert(ChangeSet.EventChange(id: r.eventID, type: r.type, name: r.name, venueID: r.venue?.id, startsOn: r.startsOn,
                                             endsOn: r.endsOn, externalIDs: ids.merging(existing?.externalIDs ?? [:]) { new, _ in new },
                                             createdBy: nil, startsAt: r.startsAt, doorsAt: r.doorsAt,
                                             status: r.status ?? "scheduled", ticketURL: r.ticketURL,
                                             rowVersion: existing?.rowVersion ?? 0, lineup: slots))
        e.songCount = max(e.songCount, r.songCount)
        if let seen { e.catalogSeenAt = seen }
        return e
    }
}

/// Prefetched rows for one merge, so a page of a thousand shows costs a handful of fetches instead
/// of several per row.
///
/// It also remembers which ids it already *knows are missing*. Without that, every new venue, artist
/// and show in a page fell through to its own fetch, and a fetch on a context holding hundreds of
/// unsaved inserts gets slower with each insert: merging 1,000 shows took ~9s on the CI simulator.
/// Now a page costs one fetch per table and one save (Wave B perf item; `LargeMergePerformanceTests`).
final class MergeLookup {
    var venues: [UUID: Venue] = [:]
    var artists: [UUID: Artist] = [:]
    var events: [UUID: LiveEvent] = [:]
    var entries: [UUID: Entry] = [:]
    var entriesByEvent: [UUID: Entry] = [:]
    /// Ids whose presence has been settled (prefetched, looked up once, or inserted by this merge).
    private var knownVenues = Set<UUID>()
    private var knownArtists = Set<UUID>()
    private var knownEvents = Set<UUID>()

    init(_ context: ModelContext, page: ChangeSet) {
        // Lineup artists and venues a page references without carrying are prefetched too.
        let venueIDs = Array(Set(page.venues.map(\.id) + page.events.compactMap(\.venueID)))
        let artistIDs = Array(Set(page.artists.map(\.id) + page.events.flatMap { ($0.lineup ?? []).map(\.artistID) }))
        let eventIDs = Array(Set(page.events.map(\.id) + page.entries.map(\.eventID)))
        knownVenues = Set(venueIDs)
        knownArtists = Set(artistIDs)
        knownEvents = Set(eventIDs)
        if !venueIDs.isEmpty {
            for v in (try? context.fetch(FetchDescriptor<Venue>(predicate: #Predicate { venueIDs.contains($0.id) }))) ?? [] {
                venues[v.id] = v
            }
        }
        if !artistIDs.isEmpty {
            for a in (try? context.fetch(FetchDescriptor<Artist>(predicate: #Predicate { artistIDs.contains($0.id) }))) ?? [] {
                artists[a.id] = a
            }
        }
        if !eventIDs.isEmpty {
            for e in (try? context.fetch(FetchDescriptor<LiveEvent>(predicate: #Predicate { eventIDs.contains($0.id) }))) ?? [] {
                events[e.id] = e
            }
        }
        for e in (try? context.fetch(FetchDescriptor<Entry>())) ?? [] {
            entries[e.id] = e
            if let ev = e.eventID ?? e.event?.id { entriesByEvent[ev] = e }
        }
    }

    /// The venue with this id, fetching only an id this lookup has never heard of.
    func venue(_ id: UUID, in context: ModelContext) -> Venue? {
        if let v = venues[id] { return v }
        guard knownVenues.insert(id).inserted else { return nil }
        let v = context.venue(id: id)
        venues[id] = v
        return v
    }

    func artist(_ id: UUID, in context: ModelContext) -> Artist? {
        if let a = artists[id] { return a }
        guard knownArtists.insert(id).inserted else { return nil }
        let a = context.artist(id: id)
        artists[id] = a
        return a
    }

    func event(_ id: UUID, in context: ModelContext) -> LiveEvent? {
        if let e = events[id] { return e }
        guard knownEvents.insert(id).inserted else { return nil }
        let e = context.liveEvent(id: id)
        events[id] = e
        return e
    }

    func add(_ e: Entry) {
        entries[e.id] = e
        if let ev = e.eventID ?? e.event?.id { entriesByEvent[ev] = e }
    }

    func remove(_ e: Entry) {
        entries[e.id] = nil
        if let ev = e.eventID ?? e.event?.id, entriesByEvent[ev]?.id == e.id { entriesByEvent[ev] = nil }
    }
}
