#if DEBUG
import AftieCore
import Foundation
import SwiftData

/// Fixtures for UI tests and demos (`-fakeBackend -seed:<name>`). The same entries are put on the
/// fake server and in the local store, so the app opens like a returning user with cached shows
/// and the first sync merges without deleting anything.
struct PreviewSeed {
    let user: UUID?
    let entries: [EntryDTO]
    /// Shows the fake server's search knows about (UI tests add these).
    var catalog: [CatalogEventDTO] = []

    static let userID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!

    /// "returning" (default): two upcoming shows and three in the archive. "empty": a brand-new user.
    /// "tour": a fuller returning user for the screenshot tour (a show tonight, two still ringing, five
    /// years of archive). "signedOut": nobody signed in.
    static func named(_ name: String?) -> PreviewSeed {
        switch name ?? "returning" {
        case "empty": PreviewSeed(user: userID, entries: [], catalog: seedCatalog())
        case "signedOut": PreviewSeed(user: nil, entries: [], catalog: seedCatalog())
        case "tour": tour()
        default: returning()
        }
    }

    struct Item {
        let title: String
        let venue: String
        let city: String
        let days: Int
        var endDays: Int?
        let status: EntryStatus
        var rating: Int?
        var caption: String?
        var festival = false
        var setlistFM: String?
    }

    /// The screenshot tour's user: real artists and rooms, dates around today.
    static func tour(today: ShowDay = .today()) -> PreviewSeed {
        let items = [
            Item(title: "Big Thief", venue: "Roundhouse", city: "London", days: 0, status: .going),
            Item(title: "Fontaines D.C.", venue: "O2 Academy Brixton", city: "London", days: 12, status: .going),
            Item(title: "Primavera Sound", venue: "Parc del Fòrum", city: "Barcelona", days: 45, endDays: 47, status: .going,
                 festival: true),
            Item(title: "Wet Leg", venue: "Alexandra Palace", city: "London", days: 80, status: .going),
            Item(title: "Wednesday", venue: "Electric Ballroom", city: "London", days: -2, status: .attended,
                 setlistFM: "seed-wednesday"),
            Item(title: "Japanese Breakfast", venue: "KOKO", city: "London", days: -5, status: .attended),
            Item(title: "Wet Leg", venue: "O2 Academy Brixton", city: "London", days: -30, status: .attended, rating: 9,
                 caption: "Chaise Longue in the encore. Unreal.", setlistFM: "seed-wetleg"),
            Item(title: "boygenius", venue: "Hyde Park", city: "London", days: -160, status: .attended, rating: 10,
                 caption: "Not Strong Enough with sixty thousand people.", setlistFM: "seed-boygenius"),
            Item(title: "Big Thief", venue: "Forest Hills Stadium", city: "Queens", days: -210, status: .attended, rating: 8),
            Item(title: "Phish", venue: "Madison Square Garden", city: "New York", days: -400, status: .attended, rating: 9,
                 setlistFM: "seed-phish"),
            Item(title: "Arctic Monkeys", venue: "Finsbury Park", city: "London", days: -540, status: .attended, rating: 7),
            Item(title: "LCD Soundsystem", venue: "Alexandra Palace", city: "London", days: -760, status: .attended, rating: 9),
            Item(title: "The National", venue: "Royal Albert Hall", city: "London", days: -1100, status: .attended, rating: 8),
            Item(title: "Radiohead", venue: "The O2", city: "London", days: -1600, status: .attended, rating: 10,
                 caption: "Everything In Its Right Place, and it was."),
        ]
        return PreviewSeed(user: userID, entries: entries(items, today: today), catalog: seedCatalog(today: today))
    }

    static func returning(today: ShowDay = .today()) -> PreviewSeed {
        let items = [
            Item(title: "Fontaines D.C.", venue: "Brixton Academy", city: "London", days: 12, status: .going),
            Item(title: "Primavera Sound", venue: "Parc del Fòrum", city: "Barcelona", days: 45, endDays: 47, status: .going,
                 festival: true),
            Item(title: "Wet Leg", venue: "O2 Academy Brixton", city: "London", days: -30, status: .attended, rating: 9,
                 caption: "Chaise Longue in the encore. Unreal.", setlistFM: "seed-wetleg"),
            Item(title: "Big Thief", venue: "Forest Hills Stadium", city: "Queens", days: -210, status: .attended, rating: 8),
            Item(title: "Phish", venue: "Madison Square Garden", city: "New York", days: -400, status: .attended,
                 setlistFM: "seed-phish"),
        ]
        return PreviewSeed(user: userID, entries: entries(items, today: today), catalog: seedCatalog(today: today))
    }

    static func entries(_ items: [Item], today: ShowDay) -> [EntryDTO] {
        let created = today.adding(days: -500).date(hour: 12)
        return items.enumerated().map { i, item -> EntryDTO in
            let n = i + 1
            let externalIDs: [String: String?] = item.setlistFM.map { ["setlistfm": $0] } ?? [:]
            let event = EventDTO(
                id: id(0xE, n),
                type: item.festival ? .festival : .show,
                name: item.title,
                startsOn: today.adding(days: item.days),
                endsOn: item.endDays.map { today.adding(days: $0) },
                externalIDs: externalIDs,
                createdBy: nil,
                venue: VenueDTO(id: id(0xB, n), name: item.venue, city: item.city, region: nil, country: nil, lat: nil, lng: nil,
                                externalIDs: nil, createdBy: nil),
                lineup: [LineupDTO(billingOrder: 0, artist: ArtistDTO(id: id(0xA, n), name: item.title, externalIDs: nil, createdBy: nil))]
            )
            return EntryDTO(id: id(0xC, n), userID: userID, status: item.status, rating: item.rating, caption: item.caption,
                            setsSeen: [], isPrivate: true, createdAt: created, updatedAt: created, event: event)
        }
    }

    /// Setlists the fake server knows, by setlist.fm id (real songs, so screenshots read true).
    static let setlists: [String: [(String, [String])]] = [
        "seed-wetleg": [("", ["Being in Love", "Wet Dream", "Angelica", "Oh No", "Too Late Now", "Ur Mum"]),
                        ("Encore", ["Chaise Longue"])],
        "seed-wednesday": [("", ["Hot Rotten Grass Smell", "Bull Believer", "Chosen to Deserve", "Quarry", "Bath County"]),
                           ("Encore", ["Got Shocked"])],
        "seed-boygenius": [("", ["Without You Without Them", "$20", "Emily I'm Sorry", "True Blue", "Satanist", "Letter to an Old Poet"]),
                           ("Encore", ["Not Strong Enough", "Salt in the Wound"])],
        "seed-phish": [("Set 1", ["Llama", "Reba", "Stash", "Bathtub Gin"]), ("Set 2", ["Tweezer", "Harry Hood", "You Enjoy Myself"]),
                       ("Encore", ["Tweezer Reprise"])],
    ]

    /// What the fake server's search finds: an upcoming show you don't have yet and a past one.
    /// Ids are fixed so UI tests can tap them (`add.result.<id>`).
    static func seedCatalog(today: ShowDay = .today()) -> [CatalogEventDTO] {
        [
            CatalogEventDTO(eventID: id(0xF, 1), setlistfmID: nil, ticketmasterID: "seed-tm-wetleg", type: .show, name: "Wet Leg",
                            startsOn: today.adding(days: 40), endsOn: nil, startsAt: nil, doorsAt: nil, status: "scheduled",
                            artist: .init(id: id(0xA, 101), name: "Wet Leg"), lineup: nil,
                            venue: .init(id: id(0xB, 101), name: "Alexandra Palace", city: "London", region: nil, country: "GB",
                                         timezone: "Europe/London"),
                            ticketURL: nil, songCount: 0),
            CatalogEventDTO(eventID: id(0xF, 2), setlistfmID: "seed-radiohead", type: .show, name: "Radiohead",
                            startsOn: ShowDay(iso: "2017-07-01")!, artist: .init(id: id(0xA, 102), name: "Radiohead"),
                            venue: .init(id: id(0xB, 102), name: "Heaton Park", city: "Manchester", region: nil, country: "GB"),
                            songCount: 24),
        ]
    }

    /// Deterministic ids, so tests can deep-link to a seeded show.
    static func id(_ kind: Int, _ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%04lX%08lX", kind, n))!
    }

    /// Writes the entries straight into SwiftData: no outbox, no widget, no sync (launch-path safe).
    @MainActor
    func populate(_ context: ModelContext) {
        for dto in entries {
            let event = context.upsert(dto.event)
            context.insert(Entry(id: dto.id, userID: dto.userID, event: event, status: dto.status, rating: dto.rating,
                                 caption: dto.caption, setsSeen: dto.setsSeen, isPrivate: dto.isPrivate,
                                 createdAt: dto.createdAt, updatedAt: dto.updatedAt))
        }
        try? context.save()
    }
}
#endif
