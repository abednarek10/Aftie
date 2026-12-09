import AftieCore
import Foundation
import Testing
@testable import AftieIngest

private func day(_ s: String) -> ShowDay { ShowDay(iso: s)! }
private let today = ShowDay(iso: "2026-12-09")!

@Suite("Name normaliser")
struct NameNormalizerTests {
    /// The server's golden cases (supabase/functions/_shared/fixtures/normalize.json): both sides
    /// must agree on what "the same name" is.
    @Test func passesTheServersGoldenCases() throws {
        let here = URL(fileURLWithPath: #filePath)
        var root = here
        for _ in 0..<6 { root.deleteLastPathComponent() }   // .../ios/Packages/AftieKit/Tests/AftieIngestTests/x.swift -> repo
        let fixture = root.appendingPathComponent("supabase/functions/_shared/fixtures/normalize.json")
        let data = try Data(contentsOf: fixture)
        struct Case: Decodable {
            let input: String
            let out: String
            enum CodingKeys: String, CodingKey { case input = "in", out }
        }
        struct File: Decodable { let names: [Case] }
        let cases = try JSONDecoder().decode(File.self, from: data).names
        #expect(cases.count >= 10)
        for c in cases {
            #expect(NameNormalizer.normalize(c.input) == c.out, "\(c.input)")
        }
    }

    @Test func tokens() {
        #expect(NameNormalizer.tokens("Fontaines D.C.") == ["fontaines", "d", "c"])
        #expect(NameNormalizer.tokens(nil).isEmpty)
    }
}

@Suite("Search query")
struct SearchQueryTests {
    @Test func pullsOutAYear() {
        let q = SearchQuery("phish 97", today: today)
        #expect(q.tokens == ["phish"])
        #expect(q.year == 1997)
        #expect(SearchQuery("rad 17", today: today).year == 2017)
        #expect(SearchQuery("Radiohead 2017", today: today).year == 2017)
        #expect(SearchQuery("Radiohead 2017", today: today).text == "radiohead")
    }

    @Test func aYearAloneIsAName() {
        let q = SearchQuery("1975", today: today)
        #expect(q.year == nil)
        #expect(q.tokens == ["1975"])
        #expect(SearchQuery("blink 182", today: today).year == nil)
    }

    @Test func searchableFromTwoCharacters() {
        #expect(!SearchQuery("w", today: today).isSearchable)
        #expect(SearchQuery("we", today: today).isSearchable)
    }
}

@Suite("Local search index")
struct LocalSearchIndexTests {
    let fontainesMine = SearchDoc(eventID: UUID(), entryID: UUID(), title: "Fontaines D.C.", venue: "Brixton Academy",
                                  city: "London", day: day("2026-12-21"))
    let fontanaCatalog = SearchDoc(eventID: UUID(), entryID: nil, title: "Fontana", venue: "Lexington", city: "London",
                                   day: day("2026-12-20"))
    let phish97 = SearchDoc(eventID: UUID(), entryID: nil, title: "Phish", venue: "Limestone", city: "Maine", day: day("1997-08-16"))
    let phish24 = SearchDoc(eventID: UUID(), entryID: nil, title: "Phish", venue: "Sphere", city: "Las Vegas", day: day("2024-04-18"))
    let wetLegFest = SearchDoc(eventID: UUID(), entryID: nil, title: "Primavera Sound", lineup: ["Wet Leg", "Fontaines D.C."],
                               venue: "Parc del Forum", city: "Barcelona", day: day("2027-05-29"), endDay: day("2027-05-31"), isFestival: true)

    var index: LocalSearchIndex { LocalSearchIndex([fontanaCatalog, phish97, phish24, wetLegFest, fontainesMine]) }

    @Test func prefixesMatchAndYourShowsComeFirst() {
        let hits = index.query(SearchQuery("fonta", today: today), today: today)
        #expect(hits.first?.doc.eventID == fontainesMine.eventID, "an artist you've seen beats one you haven't")
        #expect(hits.map(\.doc.eventID).contains(fontanaCatalog.eventID))
    }

    @Test func everyTokenMustMatch() {
        #expect(index.query(SearchQuery("fontaines brixton", today: today), today: today).map(\.doc.eventID) == [fontainesMine.eventID])
        #expect(index.query(SearchQuery("fontaines paris", today: today), today: today).isEmpty)
    }

    @Test func yearNarrows() {
        let hits = index.query(SearchQuery("phish 97", today: today), today: today)
        #expect(hits.map(\.doc.eventID) == [phish97.eventID])
    }

    @Test func titleBeatsLineupBeatsPlace() {
        let lineup = index.query(SearchQuery("wet leg", today: today), today: today)
        #expect(lineup.map(\.doc.eventID) == [wetLegFest.eventID], "lineup acts are searchable")
        let london = index.query(SearchQuery("london", today: today), today: today)
        #expect(Set(london.map(\.doc.eventID)) == [fontainesMine.eventID, fontanaCatalog.eventID])
    }

    @Test func exactWordBeatsPrefix() {
        let a = SearchDoc(eventID: UUID(), entryID: nil, title: "Big Thief", venue: nil, city: nil, day: day("2026-01-01"))
        let b = SearchDoc(eventID: UUID(), entryID: nil, title: "Bigger Stage", venue: nil, city: nil, day: day("2026-01-01"))
        let hits = LocalSearchIndex([b, a]).query(SearchQuery("big", today: today), today: today)
        #expect(hits.first?.doc.eventID == a.eventID)
    }

    @Test func upsertNeverDowngradesYourShow() {
        var idx = LocalSearchIndex([fontainesMine])
        idx.upsert(SearchDoc(eventID: fontainesMine.eventID, entryID: nil, title: "Fontaines D.C.", venue: nil, city: nil,
                             day: fontainesMine.day))
        #expect(idx.docs.first?.isMine == true)
        #expect(idx.count == 1)
    }

    @Test func fiveThousandShowsAnswerWithinTheLocalBudget() {
        var docs: [SearchDoc] = []
        let names = ["Phish", "Wet Leg", "Fontaines D.C.", "Big Thief", "Radiohead", "The National", "Wilco", "Idles"]
        for i in 0..<5_000 {
            docs.append(SearchDoc(eventID: UUID(), entryID: i % 7 == 0 ? UUID() : nil, title: "\(names[i % names.count]) \(i)",
                                  venue: "Venue \(i % 300)", city: "City \(i % 40)", day: today.adding(days: i % 4000 - 2000)))
        }
        let idx = LocalSearchIndex(docs)
        let clock = ContinuousClock()
        var durations: [Duration] = []
        for q in ["ph", "wet", "fontaines", "venue 12", "the nat", "radiohead 2019"] {
            let query = SearchQuery(q, today: today)
            durations.append(clock.measure { _ = idx.query(query, today: today) })
        }
        durations.sort()
        let median = durations[durations.count / 2]
        #expect(median < .milliseconds(50), "local search budget is < 50ms (p50 target < 5ms on device): \(median)")
    }
}

@Suite("Search merger")
struct SearchMergerTests {
    func row(_ title: String, _ d: String, group: SearchRow.Group, origin: SearchRow.Origin = .remote, songs: Int = 0,
             id: UUID = UUID()) -> SearchRow {
        SearchRow(id: id, group: group, title: title, venue: nil, city: nil, day: day(d), songCount: songs, origin: origin)
    }

    @Test func theDateDecidesTheGroup() {
        #expect(SearchMerger.group(day: day("2026-12-09"), endDay: nil, today: today, mine: false) == .comingUp)
        #expect(SearchMerger.group(day: day("2026-12-08"), endDay: nil, today: today, mine: false) == .alreadyBeen)
        #expect(SearchMerger.group(day: day("2026-12-07"), endDay: day("2026-12-10"), today: today, mine: false) == .comingUp)
        #expect(SearchMerger.group(day: day("2020-01-01"), endDay: nil, today: today, mine: true) == .yours)
    }

    @Test func arrangeOrdersEachGroup() {
        let rows = [
            row("Old", "2001-01-01", group: .alreadyBeen), row("Far", "2027-06-01", group: .comingUp),
            row("Recent", "2025-01-01", group: .alreadyBeen), row("Soon", "2026-12-20", group: .comingUp),
            row("Mine", "2024-01-01", group: .yours),
        ]
        #expect(SearchMerger.arrange(rows).map(\.title) == ["Mine", "Soon", "Far", "Recent", "Old"])
    }

    @Test func rowsAlreadyShownNeverMove() {
        let a = row("A", "2026-12-20", group: .comingUp, origin: .local)
        let b = row("B", "2020-01-01", group: .alreadyBeen, origin: .local)
        let shown = [a, b]
        // Remote brings an earlier upcoming show and a duplicate of A with a song count.
        let earlier = row("Earlier", "2026-12-10", group: .comingUp)
        var dupA = a
        dupA.origin = .remote
        dupA.songCount = 21
        let merged = SearchMerger.merge(shown: shown, incoming: [earlier, dupA])
        #expect(Array(merged.prefix(2)).map(\.id) == [a.id, b.id], "a row the user can see does not move")
        #expect(merged.count == 3, "duplicates collapse")
        #expect(merged[0].songCount == 21, "the remote copy enriches the local row")
        #expect(merged[0].origin == .both)
        #expect(merged[2].id == earlier.id, "new rows land below what's shown")
    }

    @Test func incomingDuplicatesCollapseToo() {
        let id = UUID()
        let merged = SearchMerger.merge(shown: [], incoming: [row("X", "2027-01-01", group: .comingUp, id: id),
                                                              row("X", "2027-01-01", group: .comingUp, id: id)])
        #expect(merged.count == 1)
    }
}

@Suite("Pasted links")
struct PastedLinkTests {
    @Test func stripsEverythingButTheEventPage() {
        let raw = URL(string: "http://user:pw@WWW.Ticketmaster.com:443/wet-leg-london/event/1F00?utm_source=x&email=a@b.c#seats")!
        #expect(PastedLink.sanitize(raw)?.absoluteString == "https://www.ticketmaster.com/wet-leg-london/event/1F00")
    }

    @Test func refusesNonWebLinks() {
        #expect(PastedLink.sanitize(URL(string: "mailto:someone@example.org")!) == nil)
        #expect(PastedLink.sanitize(URL(string: "file:///etc/hosts")!) == nil)
        #expect(PastedLink.sanitize(URL(string: "https://localhost/x")!) == nil)
    }

    @Test func findsTheLinkInPastedText() {
        let text = "Your tickets are ready: https://www.ticketmaster.com/event/ABC?ref=mail enjoy"
        #expect(PastedLink.firstLink(in: text)?.absoluteString == "https://www.ticketmaster.com/event/ABC")
        #expect(PastedLink.firstLink(in: "no link here") == nil)
    }
}
