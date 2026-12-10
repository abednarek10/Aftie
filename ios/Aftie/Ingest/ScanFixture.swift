#if DEBUG
import AftieCore
import AftieIngest
import Foundation

/// Seeded photo library, calendar and permission answers for Find my shows in CI, unit tests and demos
/// (`-scan:nights -permissions:granted`). CI simulators have no photo library, and the flow must be
/// provable there. The fake server's `/resolve` knows the matching catalog shows.
///
/// "nights": 40 nights out in the last year at London venues from the bundled gazetteer (36 clear,
/// 4 with only a few photos), 3 more from over a year ago (only Aftie Plus reaches them), daytime and
/// off-venue noise, and a calendar with two upcoming shows among ordinary events.
struct ScanFixture {
    var photos: [PhotoMeta] = []
    var events: [CalendarEventMeta] = []
    var catalog: [CatalogEventDTO] = []

    static let clearNights = 36
    static let fewPhotoNights = 4
    static let olderNights = 3

    static let venueNames = ["O2 Academy Brixton", "Roundhouse", "Royal Albert Hall", "KOKO", "Alexandra Palace", "Eventim Apollo",
                             "The O2", "Electric Ballroom", "Barbican Centre", "Union Chapel", "O2 Forum Kentish Town", "Scala"]
    static let artists = ["Wet Leg", "Big Thief", "Idles", "Wilco", "The National", "Phoebe Bridgers", "Boygenius", "Bon Iver",
                          "Haim", "Wolf Alice", "Caroline Polachek", "Sharon Van Etten", "Kurt Vile", "Courtney Barnett", "Mitski",
                          "Slowdive", "Beach House", "Fleet Foxes", "Vampire Weekend", "Alvvays", "Snail Mail", "Waxahatchee",
                          "Lucy Dacus", "Julien Baker", "Sufjan Stevens", "Angel Olsen", "Low", "Bright Eyes", "The War on Drugs",
                          "Arlo Parks", "Little Simz", "Black Midi", "Squid", "Dry Cleaning", "Shame", "Porridge Radio",
                          "Sorry", "Yard Act", "English Teacher", "Mdou Moctar", "Khruangbin", "Nilüfer Yanya", "Jockstrap"]

    static func named(_ name: String?, today: Date = .now, calendar: Calendar = .current,
                      gazetteer: VenueGazetteer = .bundled) -> ScanFixture {
        switch name {
        case "empty": return ScanFixture()
        default: return nights(today: today, calendar: calendar, gazetteer: gazetteer)
        }
    }

    static func nights(today: Date = .now, calendar: Calendar = .current, gazetteer: VenueGazetteer = .bundled) -> ScanFixture {
        var f = ScanFixture()
        let venues = venueNames.compactMap { gazetteer.venue(named: $0) }
        guard !venues.isEmpty else { return f }
        let todayDay = ShowDay(today, calendar: calendar)

        func addNight(_ i: Int, daysAgo: Int, photos count: Int) {
            let v = venues[i % venues.count]
            let day = todayDay.adding(days: -daysAgo, calendar: calendar)
            let artist = artists[i % artists.count]
            for k in 0..<count {
                // Within ~20m of the venue, from 20:30, every 12 minutes.
                let jitter = Double((k * 7 + i) % 9 - 4) * 0.00004
                f.photos.append(PhotoMeta(id: "fixture-\(i)-\(k)", takenAt: day.date(hour: 20, minute: 30, calendar: calendar)
                                              .addingTimeInterval(Double(k) * 720),
                                          lat: v.lat + jitter, lng: v.lng - jitter, isVideo: k == 2))
            }
            f.catalog.append(show(i, artist: artist, venue: v, day: day))
        }

        let total = clearNights + fewPhotoNights
        for i in 0..<total {
            addNight(i, daysAgo: 6 + i * 8, photos: i % 10 == 9 ? 3 : 7)  // every tenth night: only a few photos
        }
        for j in 0..<olderNights {
            addNight(total + j, daysAgo: 420 + j * 30, photos: 8)
        }

        // Noise: lunchtime photos at a venue, an evening in a park far from any venue.
        for k in 0..<30 {
            let v = venues[k % venues.count]
            let day = todayDay.adding(days: -(3 + k * 5), calendar: calendar)
            f.photos.append(PhotoMeta(id: "noise-day-\(k)", takenAt: day.date(hour: 13, minute: k % 50, calendar: calendar),
                                      lat: v.lat, lng: v.lng))
        }
        for k in 0..<12 {
            let day = todayDay.adding(days: -(10 + k * 11), calendar: calendar)
            f.photos.append(PhotoMeta(id: "noise-heath-\(k)", takenAt: day.date(hour: 21, minute: 5 * k % 60, calendar: calendar),
                                      lat: 51.5608, lng: -0.1631))
        }
        // No location at all (screenshots, scans).
        for k in 0..<10 {
            f.photos.append(PhotoMeta(id: "noise-noloc-\(k)", takenAt: todayDay.adding(days: -k, calendar: calendar)
                                          .date(hour: 22, calendar: calendar), lat: nil, lng: nil))
        }

        // Calendar: two upcoming shows among ordinary life.
        if let ally = gazetteer.venue(named: "Alexandra Palace"), let brixton = gazetteer.venue(named: "O2 Academy Brixton") {
            let a = todayDay.adding(days: 40, calendar: calendar)
            let b = todayDay.adding(days: 12, calendar: calendar)
            f.events.append(CalendarEventMeta(id: "cal-up-1", title: "Ticketmaster: Fontaines D.C.", location: "Alexandra Palace, London",
                                              start: a.date(hour: 19, calendar: calendar), end: a.date(hour: 23, calendar: calendar)))
            f.events.append(CalendarEventMeta(id: "cal-up-2", title: "Japanese House concert", location: "O2 Academy Brixton",
                                              start: b.date(hour: 19, minute: 30, calendar: calendar)))
            f.catalog.append(show(900, artist: "Fontaines D.C.", venue: ally, day: a))
            f.catalog.append(show(901, artist: "The Japanese House", venue: brixton, day: b))
        }
        let ordinary = ["Team standup", "Dentist", "Lunch with Sam", "Yoga class", "Book club", "Flight to Lisbon", "Haircut"]
        for k in 0..<60 {
            let day = todayDay.adding(days: -k * 5, calendar: calendar)
            f.events.append(CalendarEventMeta(id: "cal-noise-\(k)", title: ordinary[k % ordinary.count],
                                              start: day.date(hour: 9 + k % 9, calendar: calendar)))
        }
        return f
    }

    static func show(_ i: Int, artist: String, venue: GazetteerVenue, day: ShowDay) -> CatalogEventDTO {
        CatalogEventDTO(eventID: PreviewSeed.id(0xD, i + 1), setlistfmID: "fixture-\(i)", type: .show, name: artist, startsOn: day,
                        artist: .init(id: PreviewSeed.id(0x1A, i + 1), name: artist),
                        venue: .init(id: PreviewSeed.id(0x1B, venue.id), name: venue.name, city: venue.city, region: nil,
                                     country: venue.country),
                        songCount: 16 + i % 9)
    }
}

/// A photo library that answers the permission prompt the way the fixture says, and counts prompts
/// (a declined permission must never be asked for twice).
final class FixturePhotoSource: PhotoSource, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PhotoAccess = .notDetermined
    private let answer: PhotoAccess
    private let library: [PhotoMeta]
    private(set) var prompts = 0

    init(answer: PhotoAccess, library: [PhotoMeta], initial: PhotoAccess = .notDetermined) {
        self.answer = answer
        self.library = library
        self.state = initial
    }

    func access() -> PhotoAccess { lock.withLock { state } }

    func requestAccess() async -> PhotoAccess {
        lock.withLock {
            prompts += 1
            if state == .notDetermined { state = answer }
            return state
        }
    }

    func metas(from: Date, to: Date) async -> [PhotoMeta] {
        guard access().canRead else { return [] }
        let all = library.filter { $0.takenAt >= from && $0.takenAt <= to }
        // "Some photos": only every other night's photos are shared.
        return access() == .limited ? all.filter { $0.id.hasPrefix("fixture-") && (Int($0.id.split(separator: "-")[1]) ?? 0) % 2 == 0 } : all
    }

    func cloudIdentifiers(for localIDs: [String]) async -> [String: String] {
        Dictionary(localIDs.map { ($0, "cloud:\($0)") }, uniquingKeysWith: { first, _ in first })
    }

    @MainActor func pickMorePhotos() async {}
}

final class FixtureCalendarSource: CalendarSource, @unchecked Sendable {
    private let lock = NSLock()
    private var state: CalendarAccess = .notDetermined
    private let answer: CalendarAccess
    private let calendar: [CalendarEventMeta]
    private(set) var prompts = 0

    init(answer: CalendarAccess, events: [CalendarEventMeta], initial: CalendarAccess = .notDetermined) {
        self.answer = answer
        self.calendar = events
        self.state = initial
    }

    func access() -> CalendarAccess { lock.withLock { state } }

    func requestAccess() async -> CalendarAccess {
        lock.withLock {
            prompts += 1
            if state == .notDetermined { state = answer }
            return state
        }
    }

    func events(in window: ScanWindow) async -> [CalendarEventMeta] {
        guard access().canRead else { return [] }
        return calendar.filter { $0.start >= window.from && $0.start <= window.to }
    }
}

extension ScanEnvironment {
    /// `-scan:<fixture> -permissions:<granted|limited|denied|calendarOnly|photosOnly>`.
    static func fixture(_ name: String?, permissions: String?, plus: Bool) -> (ScanEnvironment, ScanFixture) {
        let f = ScanFixture.named(name)
        let photo: PhotoAccess
        let cal: CalendarAccess
        switch permissions ?? "granted" {
        case "denied": (photo, cal) = (.denied, .denied)
        case "limited": (photo, cal) = (.limited, .full)
        case "calendarOnly": (photo, cal) = (.denied, .full)
        case "photosOnly": (photo, cal) = (.full, .denied)
        default: (photo, cal) = (.full, .full)
        }
        let env = ScanEnvironment(photos: FixturePhotoSource(answer: photo, library: f.photos),
                                  calendar: FixtureCalendarSource(answer: cal, events: f.events),
                                  entitlements: StubEntitlements(hasAftiePlus: plus))
        return (env, f)
    }
}
#endif
