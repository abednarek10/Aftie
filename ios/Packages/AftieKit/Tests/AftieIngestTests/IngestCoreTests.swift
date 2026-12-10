import AftieCore
import Foundation
import Testing
@testable import AftieIngest

// Fixtures ---------------------------------------------------------------------------------------------

private let london: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/London")!
    return c
}()

private func day(_ s: String) -> ShowDay { ShowDay(iso: s)! }

/// A moment in London time.
private func at(_ iso: String, _ hour: Int, _ minute: Int = 0) -> Date {
    day(iso).date(hour: hour, minute: minute, calendar: london)
}

private let brixton = GazetteerVenue(id: 1, name: "O2 Academy Brixton", lat: 51.4652, lng: -0.1149, city: "London", country: "GB", kind: .venue)
private let rah = GazetteerVenue(id: 2, name: "Royal Albert Hall", lat: 51.5009, lng: -0.1774, city: "London", country: "GB", kind: .venue)
private let lexington = GazetteerVenue(id: 3, name: "The Lexington", lat: 51.5318, lng: -0.1120, city: "London", country: "GB", kind: .club)
private let hydePark = GazetteerVenue(id: 4, name: "Hyde Park", lat: 51.5073, lng: -0.1657, city: "London", country: "GB", kind: .festival)
private let metro = GazetteerVenue(id: 5, name: "Metro", lat: 41.9497, lng: -87.6588, city: "Chicago", country: "US", kind: .club)
private let forum = GazetteerVenue(id: 6, name: "Parc del Fòrum", lat: 41.4099, lng: 2.2276, city: "Barcelona", country: "ES", kind: .festival)
private let redRocks = GazetteerVenue(id: 7, name: "Red Rocks Amphitheatre", lat: 39.6654, lng: -105.2057, city: "Morrison", country: "US",
                                      kind: .amphitheatre)
private let barbican = GazetteerVenue(id: 8, name: "Barbican Centre", lat: 51.5202, lng: -0.0938, city: "London", country: "GB", kind: .venue)
private let gazetteer = VenueGazetteer(venues: [brixton, rah, lexington, hydePark, metro, forum, redRocks, barbican])

/// `n` photos at a point, one every 10 minutes from `start`, nudged a few metres apart.
private func photos(_ n: Int, near v: GazetteerVenue, offsetM: Double = 0, from start: Date, prefix: String = "p",
                    video: Bool = false) -> [PhotoMeta] {
    (0..<n).map { i in
        let jitter = Double(i % 5) * 0.00002
        return PhotoMeta(id: "\(prefix)-\(i)", takenAt: start.addingTimeInterval(Double(i) * 600),
                         lat: v.lat + offsetM / 111_000 + jitter, lng: v.lng - jitter, isVideo: video && i == 0)
    }
}

private struct Show: Sendable, Equatable {
    let id: String
    let artist: String
}

private func photoCandidate(_ v: GazetteerVenue, _ iso: String, strong: Bool = true) -> IngestCandidate {
    IngestCandidate(source: .photos, venueName: v.name, city: v.city, venueRef: VenueRef(gazetteerID: v.id), day: day(iso),
                    extraction: strong ? Extraction.photoStrong : Extraction.photoMinimum,
                    evidence: [.photoCluster(photos: strong ? 9 : 3, videos: 0, nightSpanMinutes: 120, gazetteerDistanceM: 40)],
                    assetIDs: ["a", "b", "c"])
}

private func match(_ id: String, artist: String = "Wet Leg", artistSim: Double? = nil, venueSim: Double? = 1, dateSim: Double = 1)
    -> CatalogMatch<Show> {
    CatalogMatch(event: Show(id: id, artist: artist), eventKey: id, artistSim: artistSim, venueSim: venueSim, dateSim: dateSim)
}

// Confidence -------------------------------------------------------------------------------------------

@Suite("Confidence")
struct ConfidenceTests {
    @Test func weightsRenormaliseOverWhatTheTupleCarried() {
        #expect(Confidence.match(artistSim: 1, venueSim: 1, dateSim: 1) == 1)
        // Photo night: venue and day only, both exact. Not thin: the artist is what we're finding out.
        #expect(Confidence.match(artistSim: nil, venueSim: 1, dateSim: 1) == 1)
        // A day off and only one name compared: thin, and pays the penalty.
        let thin = Confidence.match(artistSim: nil, venueSim: 1, dateSim: 0.6)
        #expect(abs(thin - ((0.30 + 0.25 * 0.6) / 0.55 - 0.1)) < 1e-9)
        // Nothing but a date: thin.
        #expect(Confidence.match(artistSim: nil, venueSim: nil, dateSim: 1) == 0.9)
        let partial = Confidence.match(artistSim: 0.9, venueSim: 0.5, dateSim: 1)
        #expect(abs(partial - (0.45 * 0.9 + 0.30 * 0.5 + 0.25)) < 1e-9)
    }

    @Test func thresholdsAreOnePlace() {
        #expect(Confidence.thresholds.autoCheck == 0.85)
        #expect(Confidence.thresholds.ask == 0.55)
        #expect(Confidence.disposition(confidence: 0.85, hasMatch: true, hasVenueAndDay: true) == .autoCheck)
        #expect(Confidence.disposition(confidence: 0.849, hasMatch: true, hasVenueAndDay: true) == .ask)
        #expect(Confidence.disposition(confidence: 0.55, hasMatch: true, hasVenueAndDay: true) == .ask)
        #expect(Confidence.disposition(confidence: 0.549, hasMatch: true, hasVenueAndDay: true) == .drop)
        #expect(Confidence.disposition(confidence: 0.99, hasMatch: false, hasVenueAndDay: true) == .ask,
                "never pre-checked without a catalog match")
        #expect(Confidence.disposition(confidence: 0.99, hasMatch: false, hasVenueAndDay: false) == .drop)
    }

    @Test func corroborationIsCapped() {
        #expect(Confidence.corroboration(independentSources: 1) == 0)
        #expect(abs(Confidence.corroboration(independentSources: 2) - 0.1) < 1e-9)
        #expect(abs(Confidence.corroboration(independentSources: 5) - 0.2) < 1e-9)
        #expect(Confidence.confidence(extraction: 0.98, match: 1, independentSources: 3) == 1)
    }
}

// Dedupe ------------------------------------------------------------------------------------------------

@Suite("Deduper")
struct DeduperTests {
    @Test func aPhotoNightAndItsCalendarEventBecomeOneCandidate() {
        let photo = photoCandidate(brixton, "2026-03-14")
        let cal = IngestCandidate(source: .calendar, artists: ["Wet Leg"], venueName: brixton.name, city: "London",
                                  venueRef: VenueRef(gazetteerID: brixton.id), day: day("2026-03-14"), extraction: 0.85,
                                  evidence: [.calendar(titleMatched: false, locationMatched: true, ticketKeyword: true)])
        let other = photoCandidate(rah, "2026-03-15")
        let merged = Deduper.merge([photo, cal, other])
        #expect(merged.count == 2)
        let night = merged[0]
        #expect(Set(night.sources) == [.photos, .calendar])
        #expect(night.headliner == "Wet Leg", "the calendar filled in the artist")
        #expect(night.assetIDs == ["a", "b", "c"], "the photos stay attached")
        #expect(night.evidence.count == 2)
        #expect(night.extraction == 0.85)
    }

    @Test func sameArtistSameDayMergesEvenWithDifferentVenueSpellings() {
        let a = IngestCandidate(source: .calendar, artists: ["The National"], venueName: "Brixton", day: day("2025-06-01"), extraction: 0.7)
        let b = IngestCandidate(source: .share, artists: ["National"], venueName: "O2 Academy Brixton", day: day("2025-06-01"), extraction: 0.98)
        #expect(Deduper.merge([a, b]).count == 1)
    }

    @Test func archivedShowsAreDuplicatesByVenueArtistOrVendorID() {
        let existing = [
            ExistingShow(entryID: "e1", eventKey: "ev1", day: day("2026-03-14"), venue: "O2 Academy Brixton", headliner: "Wet Leg"),
            ExistingShow(entryID: "e2", eventKey: "ev2", day: day("2025-07-04"), endDay: day("2025-07-06"), venue: "Hyde Park",
                         headliner: "BST Hyde Park", externalRefs: ["ticketmaster": "TM1"]),
        ]
        #expect(Deduper.duplicate(of: photoCandidate(brixton, "2026-03-14"), in: existing)?.entryID == "e1")
        #expect(Deduper.duplicate(of: photoCandidate(brixton, "2026-03-15"), in: existing) == nil, "another night")
        #expect(Deduper.duplicate(of: photoCandidate(hydePark, "2025-07-05"), in: existing)?.entryID == "e2", "inside a festival's days")
        let byID = IngestCandidate(source: .share, day: day("2030-01-01"), externalRefs: ["ticketmaster": "TM1"], extraction: 0.98)
        #expect(Deduper.duplicate(of: byID, in: existing)?.entryID == "e2")
        let artist = IngestCandidate(source: .calendar, artists: ["Wet Leg"], day: day("2026-03-14"), extraction: 0.7)
        #expect(Deduper.duplicate(of: artist, in: existing)?.entryID == "e1")
    }

    @Test func dismissalKeysAreOneWayAndStable() {
        let a = photoCandidate(brixton, "2026-03-14")
        let b = photoCandidate(brixton, "2026-03-14")
        let key = Deduper.dismissalKey(a)
        #expect(key == Deduper.dismissalKey(b), "the same night, scanned again, has the same key")
        #expect(key.count == 64 && key.allSatisfy(\.isHexDigit))
        #expect(key != Deduper.dismissalKey(photoCandidate(brixton, "2026-03-15")))
    }

    @Test func jaroWinklerBehaves() {
        #expect(Similarity.jaroWinkler("brixton academy", "brixton academy") == 1)
        #expect(Similarity.jaroWinkler("fontaines dc", "fontaines d c") > 0.9)
        #expect(Similarity.jaroWinkler("wet leg", "big thief") < 0.6)
        #expect(Similarity.jaroWinkler("", "x") == 0)
    }
}

// Resolver ----------------------------------------------------------------------------------------------

/// Records what went over the "wire" and how many calls were in flight at once.
private actor Wire {
    var calls: [[ResolveTuple]] = []
    var inFlight = 0
    var peak = 0
    func begin(_ t: [ResolveTuple]) {
        calls.append(t)
        inFlight += 1
        peak = max(peak, inFlight)
    }
    func end() { inFlight -= 1 }
}

@Suite("Candidate resolver")
struct CandidateResolverTests {
    @Test func batchesOfAtMost25WithTwoInFlightNewestFirst() async throws {
        let wire = Wire()
        let resolver = CandidateResolver<Show>(lookup: { tuples in
            await wire.begin(tuples)
            try await Task.sleep(for: .milliseconds(20))
            await wire.end()
            return tuples.map { [match("ev-\($0.day.iso)-\($0.venue ?? "")")] }
        })
        let start = day("2026-01-01")
        let candidates = (0..<60).map { i in photoCandidate(i % 2 == 0 ? brixton : rah, start.adding(days: -i, calendar: london).iso) }
        let out = await resolver.resolveAll(candidates)
        let calls = await wire.calls
        #expect(calls.map(\.count).sorted(by: >) == [25, 25, 10])
        #expect(await wire.peak <= 2)
        #expect(out.count == 60)
        #expect(calls.contains { $0.first?.day == start }, "the newest night is in the first batches")
        #expect(calls.first { $0.count == 10 }?.allSatisfy { $0.day < start.adding(days: -49, calendar: london) } == true,
                "the oldest nights go last, so the reveal fills from the top")
    }

    @Test func onlyArtistVenueCityVenueIDAndDayLeaveThePhone() throws {
        var c = photoCandidate(brixton, "2026-03-14")
        c.venueRef?.external = ["ticketmaster": "KovZ9177"]
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c.tuple)) as! [String: Any]
        #expect(Set(json.keys).isSubset(of: ["artist", "venue", "city", "venue_ext", "day"]))
        #expect(json["day"] as? String == "2026-03-14")
        let text = String(data: try JSONEncoder().encode(c.tuple), encoding: .utf8)!
        for leak in ["lat", "lng", "51.46", "photo", "asset", "gazetteer"] {
            #expect(!text.contains(leak), "\(leak) must not be on the wire: \(text)")
        }
    }

    @Test func aStrongPhotoNightWithAUniqueCatalogShowIsPreChecked() async {
        let resolver = CandidateResolver<Show>(lookup: { tuples in tuples.map { _ in [match("ev1")] } })
        let r = await resolver.resolveAll([photoCandidate(brixton, "2026-03-14")])
        #expect(r.first?.disposition == .autoCheck)
        #expect(abs((r.first?.confidence ?? 0) - 0.9) < 1e-9)
    }

    @Test func ambiguousOrWeakNightsAreAskedNotChecked() async {
        let two = CandidateResolver<Show>(lookup: { tuples in tuples.map { _ in [match("ev1"), match("ev2", venueSim: 0.9)] } })
        #expect(await two.resolveAll([photoCandidate(brixton, "2026-03-14")]).first?.disposition == .ask)
        let one = CandidateResolver<Show>(lookup: { tuples in tuples.map { _ in [match("ev1")] } })
        let weak = await one.resolveAll([photoCandidate(brixton, "2026-03-14", strong: false)])
        #expect(weak.first?.disposition == .ask)
        #expect(abs((weak.first?.confidence ?? 0) - 0.65) < 1e-9)
    }

    @Test func noCatalogShowMakesAWeakNightDropAndAStrongOneAsk() async {
        let empty = CandidateResolver<Show>(lookup: { tuples in tuples.map { _ in [] } })
        #expect(await empty.resolveAll([photoCandidate(brixton, "2026-03-14", strong: false)]).isEmpty == false)
        let weak = await empty.resolveAll([photoCandidate(brixton, "2026-03-14", strong: false)])
        #expect(weak.first?.disposition == .drop)
        let strong = await empty.resolveAll([photoCandidate(brixton, "2026-03-14")])
        #expect(strong.first?.disposition == .ask)
        #expect(strong.first?.match == nil)
    }

    @Test func offlineKeepsCandidatesUnresolvedAndAsked() async {
        struct Offline: Error {}
        let resolver = CandidateResolver<Show>(lookup: { _ in throw Offline() })
        let r = await resolver.resolveAll([photoCandidate(brixton, "2026-03-14")])
        #expect(r.first?.unresolved == true)
        #expect(r.first?.disposition == .ask, "venue and date known: it asks, and finishes online")
    }

    @Test func archivedAndDismissedNightsNeverComeBack() async {
        let existing = [ExistingShow(entryID: "e9", eventKey: "ev-archived", day: day("2024-05-05"), venue: "Somewhere else", headliner: "Other")]
        let dismissed = Deduper.dismissalKey(photoCandidate(rah, "2026-02-02"))
        let resolver = CandidateResolver<Show>(existing: existing, dismissed: [dismissed], lookup: { tuples in
            tuples.map { $0.day.iso == "2024-05-05" ? [match("ev-archived")] : [match("ev-new")] }
        })
        let r = await resolver.resolveAll([photoCandidate(brixton, "2024-05-05"), photoCandidate(rah, "2026-02-02")])
        #expect(r.count == 1, "the dismissed night is gone before any network")
        #expect(r.first?.disposition == .duplicateOfEntry("e9"), "a catalog hit on an archived show is hidden")
    }

    @Test func aCandidateWithNothingToLookUpIsDropped() async {
        let resolver = CandidateResolver<Show>(lookup: { tuples in tuples.map { _ in [] } })
        let bare = IngestCandidate(source: .calendar, day: day("2026-01-01"), extraction: 0.6)
        #expect(await resolver.resolveAll([bare]).isEmpty)
    }
}

// Photos ------------------------------------------------------------------------------------------------

@Suite("Photo clustering")
struct PhotoClusteringTests {
    @Test func nightsAreClusteredByEveningAndPlace() {
        var all = photos(8, near: brixton, from: at("2026-03-14", 21, 0), prefix: "brixton")
        all += photos(4, near: rah, from: at("2026-03-14", 21, 30), prefix: "rah")      // same evening, elsewhere
        all += photos(5, near: brixton, from: at("2026-03-15", 13, 0), prefix: "lunch")  // daytime: ignored
        all += photos(2, near: lexington, from: at("2026-03-16", 22, 0), prefix: "few")  // too few
        all.append(PhotoMeta(id: "noloc", takenAt: at("2026-03-14", 22), lat: nil, lng: nil))
        let nights = PhotoClusterer.nights(all, calendar: london)
        #expect(nights.count == 2)
        let b = nights.first { $0.assetIDs.first == "brixton-0" }
        #expect(b?.photos == 8)
        #expect(b?.day == day("2026-03-14"))
        #expect(b?.spanMinutes == 70)
    }

    @Test func afterMidnightBelongsToTheNightBefore() {
        let late = photos(3, near: brixton, from: at("2026-03-15", 0, 30), prefix: "late")
        let early = photos(3, near: brixton, from: at("2026-03-14", 22, 0), prefix: "early")
        let nights = PhotoClusterer.nights(late + early, calendar: london)
        #expect(nights.count == 1)
        #expect(nights.first?.day == day("2026-03-14"))
        #expect(nights.first?.photos == 6)
    }

    @Test func aVideoAndAPhotoAreEnough() {
        let n = PhotoClusterer.nights(photos(2, near: brixton, from: at("2026-03-14", 21), video: true), calendar: london)
        #expect(n.count == 1)
        #expect(n.first?.videos == 1)
    }

    @Test func clustersMatchVenuesByDistanceAndSize() {
        // 120m from a venue (radius 200): strong. 250m from a club (radius 150): no match.
        // 700m from a festival field (radius 900): a match.
        var all = photos(7, near: brixton, offsetM: 120, from: at("2026-03-14", 20))
        all += photos(7, near: lexington, offsetM: 250, from: at("2026-03-20", 21), prefix: "lex")
        all += photos(4, near: hydePark, offsetM: 700, from: at("2026-07-05", 18), prefix: "bst")
        let candidates = PhotoClusterer.candidates(from: PhotoClusterer.nights(all, calendar: london), gazetteer: gazetteer, calendar: london)
        #expect(candidates.count == 2)
        let b = candidates.first { $0.venueRef?.gazetteerID == brixton.id }
        #expect(b?.extraction == Extraction.photoStrong)
        #expect(b?.venueName == "O2 Academy Brixton")
        #expect(b?.photoCount == 7)
        let park = candidates.first { $0.venueRef?.gazetteerID == hydePark.id }
        #expect(park?.extraction == Extraction.photoMinimum, "few photos, far from the centre: the minimum rule")
    }

    @Test func twentyThousandPhotosClusterInUnderTwoSeconds() {
        var all: [PhotoMeta] = []
        all.reserveCapacity(20_000)
        let base = at("2024-01-01", 12)
        for i in 0..<20_000 {
            let v = [brixton, rah, lexington, barbican][i % 4]
            let t = base.addingTimeInterval(Double(i) * 1_800) // every 30 minutes for ~13 months
            all.append(PhotoMeta(id: "x\(i)", takenAt: t, lat: v.lat + Double(i % 7) * 0.0001, lng: v.lng, isVideo: i % 50 == 0))
        }
        let clock = ContinuousClock()
        var nights: [PhotoNight] = []
        var candidates: [IngestCandidate] = []
        let elapsed = clock.measure {
            nights = PhotoClusterer.nights(all, calendar: london)
            candidates = PhotoClusterer.candidates(from: nights, gazetteer: gazetteer, calendar: london)
        }
        print("PERF cluster 20k photos: \(elapsed), \(nights.count) nights, \(candidates.count) candidates")
        #expect(nights.count > 300)
        #expect(elapsed < .seconds(2))
    }

    @Test func dayNumbersRoundTrip() {
        for iso in ["1970-01-01", "2000-02-29", "2024-12-31", "1999-03-01", "2026-12-10"] {
            let d = day(iso)
            #expect(ShowDay(dayNumber: d.dayNumber) == d)
        }
    }
}

// Gazetteer ---------------------------------------------------------------------------------------------

@Suite("Venue gazetteer")
struct GazetteerTests {
    @Test func theBundledIndexLoadsAndAnswers() {
        let g = VenueGazetteer.bundled
        #expect(g.count >= 300)
        let msg = g.nearest(lat: 40.7507, lng: -73.9930)
        #expect(msg?.venue.name == "Madison Square Garden")
        #expect((msg?.distanceM ?? 1_000) < 60)
        #expect(g.nearest(lat: 0.5, lng: -30) == nil, "the middle of the Atlantic is not a venue")
        #expect(Set(g.venues.map(\.id)).count == g.count, "ids are unique")
    }

    @Test func radiusFollowsTheVenueSize() {
        let clubEdge = gazetteer.nearest(lat: lexington.lat + 140 / 111_000.0, lng: lexington.lng)
        #expect(clubEdge?.venue.id == lexington.id)
        #expect(gazetteer.nearest(lat: lexington.lat + 200 / 111_000.0, lng: lexington.lng) == nil, "a club is a doorway")
        #expect(gazetteer.nearest(lat: hydePark.lat + 800 / 111_000.0, lng: hydePark.lng)?.venue.id == hydePark.id,
                "a festival is a field")
    }

    @Test func venuesAreFoundInCalendarText() {
        #expect(gazetteer.venues(mentionedIn: "O2 Academy Brixton, 211 Stockwell Rd, London SW9").first?.id == brixton.id)
        #expect(gazetteer.venues(mentionedIn: "Wet Leg at the Royal Albert Hall").first?.id == rah.id)
        #expect(gazetteer.venues(mentionedIn: "Metro, 3730 N Clark St, Chicago").first?.id == metro.id)
        #expect(gazetteer.venues(mentionedIn: "Take the metro to work").isEmpty, "one-word names only at the start")
        #expect(gazetteer.venues(mentionedIn: "Lexington Avenue").isEmpty)
        #expect(gazetteer.venues(mentionedIn: "Parc del Forum, Barcelona").first?.id == forum.id, "accents don't matter")
    }

    @Test func parsesTheBundledFormat() {
        let g = VenueGazetteer(tsv: "# header\n1\tVega\t55.668\t12.5444\tCopenhagen\tDK\tvenue\nbad line\n2\tX\tnope\t1\t\t\tclub\n")
        #expect(g.count == 1)
        #expect(g.venues.first?.kind == .venue)
    }
}

// Calendar ----------------------------------------------------------------------------------------------

@Suite("Calendar classifier")
struct CalendarClassifierTests {
    /// 200 events: a year of ordinary life with six shows in it.
    static func fixture() -> [CalendarEventMeta] {
        var events: [CalendarEventMeta] = [
            CalendarEventMeta(id: "s1", title: "Wet Leg", location: "O2 Academy Brixton, 211 Stockwell Rd, London",
                              start: at("2026-03-14", 19), end: at("2026-03-14", 23)),
            CalendarEventMeta(id: "s2", title: "Ticketmaster: Fontaines D.C.", location: "Royal Albert Hall",
                              start: at("2026-04-02", 19, 30)),
            CalendarEventMeta(id: "s3", title: "Phoebe Bridgers concert", start: at("2026-05-10", 20)),
            CalendarEventMeta(id: "s4", title: "Primavera Sound", location: "Parc del Fòrum, Barcelona",
                              start: at("2026-06-04", 0), end: at("2026-06-07", 0), isAllDay: true),
            CalendarEventMeta(id: "s5", title: "Big Thief", location: "Metro, 3730 N Clark St, Chicago", start: at("2026-08-21", 21)),
            CalendarEventMeta(id: "s6", title: "Gig: Idles @ Red Rocks", start: at("2026-09-12", 19)),
        ]
        let noise: [(String, String?, Int)] = [
            ("Team standup", nil, 9), ("Dentist", "Smile Dental, 4 High St", 14), ("Lunch with Sam", nil, 12),
            ("Flight to Berlin", "LHR Terminal 5", 7), ("Dinner at Dishoom", "Dishoom Shoreditch", 19), ("Book club", nil, 19),
            ("Take the metro to work", nil, 8), ("Yoga class", "The Studio", 18), ("Birthday drinks", "The Lexington pub garden", 20),
            ("Quarterly review", "Room 4", 15), ("Royal Albert Hall tour", nil, 10), ("Concert hall tour", nil, 11),
            ("Pick up dry cleaning", nil, 17), ("1:1 with Alex", nil, 10), ("Gym", nil, 7), ("Parents evening at school", nil, 18),
            ("Rent due", nil, 9), ("Haircut", "Barbers", 16), ("Call mum", nil, 20), ("Sprint planning", "Zoom", 11),
            ("Meeting at Barbican Centre", "Barbican Centre, Silk St", 10), ("Movie night", nil, 20), ("Pub quiz", "The Crown", 20),
            ("Vet appointment", nil, 9), ("Football", "Hackney Marshes", 10),
        ]
        var i = 0
        while events.count < 200 {
            let (title, location, hour) = noise[i % noise.count]
            let d = day("2026-01-01").adding(days: i, calendar: london)
            events.append(CalendarEventMeta(id: "n\(i)", title: title, location: location, start: at(d.iso, hour)))
            i += 1
        }
        return events
    }

    @Test func twoHundredEventsHoldSixShows() {
        let found = CalendarClassifier.candidates(Self.fixture(), gazetteer: gazetteer, calendar: london)
        #expect(found.count == 6, "\(found.map { ($0.headliner ?? "-", $0.venueName ?? "-") })")
        let byDay = Dictionary(uniqueKeysWithValues: found.map { ($0.day.iso, $0) })
        #expect(byDay["2026-03-14"]?.headliner == "Wet Leg")
        #expect(byDay["2026-03-14"]?.venueName == "O2 Academy Brixton")
        #expect(byDay["2026-04-02"]?.headliner == "Fontaines D.C.")
        #expect(byDay["2026-04-02"]?.extraction == Extraction.calendarTicketAndVenue)
        #expect(byDay["2026-05-10"]?.headliner == "Phoebe Bridgers")
        #expect(byDay["2026-05-10"]?.venueName == nil, "no venue guessed from nothing")
        #expect(byDay["2026-06-04"]?.endDay == day("2026-06-06"), "an all-day run is a festival's days")
        #expect(byDay["2026-08-21"]?.venueName == "Metro")
        #expect(byDay["2026-09-12"]?.headliner == "Idles")
        #expect(found.allSatisfy { $0.source == .calendar })
    }

    @Test func aHomeAddressIsNeverAVenue() {
        let e = CalendarEventMeta(id: "x", title: "Wet Leg concert", location: "12 Acacia Avenue, Leeds", start: at("2026-03-14", 20))
        let c = CalendarClassifier.classify(e, gazetteer: gazetteer, calendar: london)
        #expect(c?.venueName == nil)
        #expect(c?.headliner == "Wet Leg")
        #expect(!(String(data: try! JSONEncoder().encode(c!.tuple), encoding: .utf8)!.contains("Acacia")))
    }

    @Test func knownArtistsCountEvenWithoutTicketWords() {
        let e = CalendarEventMeta(id: "x", title: "Big Thief!!", start: at("2026-02-01", 20))
        #expect(CalendarClassifier.classify(e, gazetteer: gazetteer, calendar: london) == nil)
        let c = CalendarClassifier.classify(e, gazetteer: gazetteer, knownArtists: ["big thief"], calendar: london)
        #expect(c?.headliner == "Big Thief")
    }

    @Test func artistGuesses() {
        #expect(CalendarClassifier.guessArtist("Wet Leg at O2 Academy Brixton", venue: brixton) == "Wet Leg")
        #expect(CalendarClassifier.guessArtist("Concert: Wilco", venue: nil) == "Wilco")
        #expect(CalendarClassifier.guessArtist("Idles - Brixton (doors 7pm)", venue: nil) == "Idles")
        #expect(CalendarClassifier.guessArtist("Big Thief live", venue: nil) == "Big Thief")
        #expect(CalendarClassifier.guessArtist("concert tickets", venue: nil) == nil)
    }
}

// Reveal ------------------------------------------------------------------------------------------------

@Suite("Reveal board")
struct RevealBoardTests {
    private func describe(_ s: Show) -> (title: String, venue: String?, city: String?, day: ShowDay, endDay: ShowDay?) {
        (s.artist, nil, nil, day(String(s.id.suffix(10))), nil)
    }

    private func resolved(_ c: IngestCandidate, _ key: String?, _ artist: String, _ d: Disposition, conf: Double)
        -> ResolvedCandidate<Show> {
        ResolvedCandidate(candidate: c, match: key.map { match($0, artist: artist) }, confidence: conf, disposition: d)
    }

    @Test func cardsStreamDedupeAndCount() {
        var board = RevealBoard<Show>(today: day("2026-12-10"))
        board.absorb([
            resolved(photoCandidate(brixton, "2026-03-14"), "ev-2026-03-14", "Wet Leg", .autoCheck, conf: 0.9),
            resolved(photoCandidate(rah, "2025-11-02"), "ev-2025-11-02", "Wilco", .autoCheck, conf: 0.9),
            resolved(photoCandidate(lexington, "2026-01-20", strong: false), nil, "", .ask, conf: 0.6),
            resolved(photoCandidate(brixton, "2024-01-01"), "ev-2024-01-01", "Old", .duplicateOfEntry("e1"), conf: 1),
            resolved(photoCandidate(brixton, "2024-02-02"), nil, "", .drop, conf: 0.3),
        ], describe: describe)
        // The calendar event for the same Wet Leg show arrives in a later batch.
        var cal = photoCandidate(brixton, "2026-03-14")
        cal.sources = [.calendar]
        board.absorb([resolved(cal, "ev-2026-03-14", "Wet Leg", .autoCheck, conf: 0.95),
                      resolved(photoCandidate(rah, "2027-02-01"), "ev-2027-02-01", "Big Thief", .autoCheck, conf: 0.95)],
                     describe: describe)

        #expect(board.found == 4)
        #expect(board.keepCount == 3, "the question isn't kept until the user says yes")
        #expect(board.alreadyArchived == 1)
        #expect(board.years.map(\.year) == [2026, 2025], "newest year first")
        #expect(board.upcoming.map(\.title) == ["Big Thief"])
        #expect(board.questions.count == 1)
        #expect(board.earliest?.title == "Wilco")
        #expect(!board.calendarOnly)

        let q = board.questions[0].id
        board.confirm(q)
        #expect(board.keepCount == 4)
        board.toggle(board.years[0].cards[0].id)
        #expect(board.keepCount == 3, "a tap un-keeps")
        let key = board.dismiss(q)
        #expect(key?.count == 64)
        #expect(board.found == 3)
    }

    @Test func calendarOnlyRevealsSaySo() {
        var board = RevealBoard<Show>(today: day("2026-12-10"))
        var c = photoCandidate(brixton, "2026-03-14")
        c.sources = [.calendar]
        board.absorb([resolved(c, "ev-2026-03-14", "Wet Leg", .autoCheck, conf: 0.9)], describe: describe)
        #expect(board.calendarOnly)
        #expect(Copy.Reveal.counter(board.found, calendarOnly: board.calendarOnly) == "WE FOUND ONE SHOW IN YOUR CALENDAR.")
    }

    @Test func theCopyReadsRight() {
        #expect(Copy.Reveal.counter(37) == "WE FOUND 37 NIGHTS OUT.")
        #expect(Copy.Reveal.counter(1) == "WE FOUND ONE NIGHT OUT.")
        #expect(Copy.Reveal.counter(3, calendarOnly: true) == "WE FOUND 3 SHOWS IN YOUR CALENDAR.")
        #expect(Copy.Reveal.keepAll(34) == "Keep all 34")
        #expect(Copy.Reveal.earliest("Wilco", year: 2014) == "The earliest: Wilco, 2014.")
        #expect(Copy.Reveal.evidence(photos: 14) == "14 photos that night")
        #expect(IngestAnalytics.bucket(0) == "0")
        #expect(IngestAnalytics.bucket(4) == "2-5")
        #expect(IngestAnalytics.bucket(37) == "21+")
    }

    @Test func theFreeScanLooksBackTwelveMonths() {
        let now = at("2026-12-10", 12)
        let free = ScanWindow.make(now: now, hasPlus: false, calendar: london)
        #expect(free.limitedByPlan)
        #expect(ShowDay(free.from, calendar: london) == day("2025-12-10"))
        #expect(ShowDay(free.to, calendar: london) == day("2027-12-10"), "upcoming shows a year ahead")
        #expect(free.photoRange(now: now).to == now)
        #expect(free.yearlyChunks(calendar: london).count == 2)
        let plus = ScanWindow.make(now: now, hasPlus: true, calendar: london)
        #expect(!plus.limitedByPlan)
        #expect(ShowDay(plus.from, calendar: london).year == 2001)
    }
}
