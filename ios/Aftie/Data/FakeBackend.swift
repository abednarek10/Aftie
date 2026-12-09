#if DEBUG
import AftieCore
import Foundation

/// In-memory server used by unit tests and SwiftUI previews. Behaves like the real backend
/// closely enough to exercise the outbox: honors (user_id, event_id) uniqueness, cascades
/// manual-event deletes, and can be switched "offline".
actor FakeBackend: Backend {
    private(set) var pushed: [Mutation] = []
    private(set) var analytics: [AnalyticsRow] = []
    private(set) var diagnostics: [DiagnosticRow] = []
    private var events: [UUID: EventDTO] = [:]
    private var entries: [UUID: EntryDTO] = [:]
    var isOnline = true
    var cannedResults: [SearchResultDTO] = []

    init(seedEvents: [EventDTO] = [], seedEntries: [EntryDTO] = []) {
        for e in seedEvents { events[e.id] = e }
        for entry in seedEntries {
            events[entry.event.id] = entry.event
            entries[entry.id] = entry
        }
    }

    func setOnline(_ online: Bool) { isOnline = online }
    func setResults(_ r: [SearchResultDTO]) { cannedResults = r }
    func serverEntries() -> [EntryDTO] { Array(entries.values) }
    func seed(event: EventDTO) { events[event.id] = event }
    /// Simulate a change made on another device.
    func remoteDelete(entryID: UUID) { entries[entryID] = nil }

    func push(_ mutation: Mutation) async throws {
        guard isOnline else { throw BackendError.offline }
        pushed.append(mutation)
        switch mutation {
        case let .upsertManualEvent(b):
            events[b.event.id] = EventDTO(
                id: b.event.id, type: b.event.type, name: b.event.name, startsOn: b.event.startsOn, endsOn: b.event.endsOn,
                externalIDs: [:], createdBy: b.event.createdBy,
                venue: b.venue.map { VenueDTO(id: $0.id, name: $0.name, city: $0.city, region: nil, country: nil, lat: nil, lng: nil,
                                              externalIDs: [:], createdBy: $0.createdBy) },
                lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: b.artist.id, name: b.artist.name, externalIDs: [:],
                                                                       createdBy: b.artist.createdBy))]
            )
        case let .deleteManualEvent(id):
            events[id] = nil
            entries = entries.filter { $0.value.event.id != id }
        case let .upsertEntry(row):
            guard let event = events[row.eventID] else { throw BackendError.rejected("23503 event not visible") }
            // unique (user_id, event_id): last write wins, keep one row
            entries = entries.filter { !($0.value.userID == row.userID && $0.value.event.id == row.eventID) }
            entries[row.id] = EntryDTO(id: row.id, userID: row.userID, status: row.status, rating: row.rating, caption: row.caption,
                                       setsSeen: row.setsSeen, isPrivate: row.isPrivate, createdAt: .now, updatedAt: .now, event: event)
        case let .deleteEntry(id):
            entries[id] = nil
        case .updateProfile:
            break
        case let .track(row):
            analytics.append(row)
        case let .diagnostic(row):
            diagnostics.append(row)
        }
    }

    func pullEntries() async throws -> [EntryDTO] {
        guard isOnline else { throw BackendError.offline }
        return Array(entries.values)
    }

    func search(_ query: String, mode: SearchMode) async throws -> [SearchResultDTO] {
        guard isOnline else { throw BackendError.offline }
        for r in cannedResults where events[r.eventID] == nil {
            events[r.eventID] = EventDTO(
                id: r.eventID, type: r.type, name: r.name, startsOn: r.startsOn, endsOn: nil,
                externalIDs: ["setlistfm": r.setlistfmID], createdBy: nil,
                venue: r.venue.map { VenueDTO(id: $0.id, name: $0.name, city: $0.city, region: $0.region, country: $0.country,
                                              lat: nil, lng: nil, externalIDs: nil, createdBy: nil) },
                lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: r.artist.id, name: r.artist.name, externalIDs: nil, createdBy: nil))]
            )
        }
        return cannedResults
    }

    func setlist(eventID: UUID) async throws -> SetlistDTO {
        guard isOnline else { throw BackendError.offline }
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
}
#endif
