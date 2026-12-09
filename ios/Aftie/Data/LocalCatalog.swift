import AftieCore
import Foundation
import SwiftData

/// Upsert helpers that map server DTOs into the local SwiftData mirror.
@MainActor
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

    func entry(forEventID eventID: UUID) -> Entry? {
        // Relationship-keypath predicates are fragile in SwiftData; filter in memory (entries are few).
        (try? fetch(FetchDescriptor<Entry>()))?.first { $0.event?.id == eventID }
    }

    @discardableResult
    func upsert(_ dto: VenueDTO) -> Venue {
        let v = venue(id: dto.id) ?? { let v = Venue(id: dto.id, name: dto.name, isPrivate: dto.createdBy != nil); insert(v); return v }()
        v.name = dto.name
        v.city = dto.city
        v.region = dto.region
        v.country = dto.country
        v.lat = dto.lat
        v.lng = dto.lng
        v.externalIDs = dto.externalIDs?.compacted ?? [:]
        v.isPrivate = dto.createdBy != nil
        return v
    }

    @discardableResult
    func upsert(_ dto: ArtistDTO) -> Artist {
        let a = artist(id: dto.id) ?? { let a = Artist(id: dto.id, name: dto.name, isPrivate: dto.createdBy != nil); insert(a); return a }()
        a.name = dto.name
        a.externalIDs = dto.externalIDs?.compacted ?? [:]
        a.isPrivate = dto.createdBy != nil
        return a
    }

    @discardableResult
    func upsert(_ dto: EventDTO) -> LiveEvent {
        let venue = dto.venue.map { upsert($0) }
        let e = liveEvent(id: dto.id) ?? {
            let e = LiveEvent(id: dto.id, type: dto.type, name: dto.name, venue: venue, startsOn: dto.startsOn,
                              endsOn: dto.endsOn, isPrivate: dto.createdBy != nil)
            insert(e)
            return e
        }()
        e.typeRaw = dto.type.rawValue
        e.name = dto.name
        e.venue = venue
        e.startsOn = dto.startsOn.iso
        e.endsOn = dto.endsOn?.iso
        e.externalIDs = dto.externalIDs?.compacted ?? [:]
        e.isPrivate = dto.createdBy != nil

        if let lineup = dto.lineup {
            var desired: [(artist: Artist, order: Int)] = []
            for slot in lineup {
                if let a = slot.artist { desired.append((upsert(a), slot.billingOrder)) }
            }
            let currentKey = e.lineup.sorted { $0.billingOrder < $1.billingOrder }.map { "\($0.artist?.id.uuidString ?? "-")#\($0.billingOrder)" }
            let desiredKey = desired.sorted { $0.order < $1.order }.map { "\($0.artist.id.uuidString)#\($0.order)" }
            if currentKey != desiredKey {
                for slot in e.lineup { delete(slot) }
                e.lineup = desired.map { LineupSlot(event: e, artist: $0.artist, billingOrder: $0.order) }
            }
        }
        return e
    }

    /// Upsert a shared-catalog event from a search result (no network needed — ids are canonical).
    @discardableResult
    func upsert(_ r: SearchResultDTO) -> LiveEvent {
        upsert(EventDTO(
            id: r.eventID,
            type: r.type,
            name: r.name,
            startsOn: r.startsOn,
            endsOn: nil,
            externalIDs: ["setlistfm": r.setlistfmID],
            createdBy: nil,
            venue: r.venue.map {
                VenueDTO(id: $0.id, name: $0.name, city: $0.city, region: $0.region, country: $0.country,
                         lat: nil, lng: nil, externalIDs: nil, createdBy: nil)
            },
            lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: r.artist.id, name: r.artist.name, externalIDs: nil, createdBy: nil))]
        ))
    }
}
