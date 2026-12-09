import AftieCore
import AftieIngest
import Foundation
import SwiftData
import Testing
@testable import Aftie

@MainActor
@Suite("Home sections")
struct HomeSectionsTests {
    @Test func stillRingingIsLastWeeksUnratedShows() async throws {
        let phone = try Device(user: UUID(), backend: FakeBackend())
        let today = ShowDay.today()
        let fresh = try phone.store.addManual(title: "Wednesday", venueName: nil, city: nil, date: today.adding(days: -2), status: .attended)
        let rated = try phone.store.addManual(title: "Idles", venueName: nil, city: nil, date: today.adding(days: -3), status: .attended)
        try phone.store.rate(rated, 8)
        let old = try phone.store.addManual(title: "Wilco", venueName: nil, city: nil, date: today.adding(days: -20), status: .attended)
        let attended = phone.entries().filter { $0.status == .attended }

        let ringing = HomeSections.stillRinging(attended, today: today)
        #expect(ringing.map(\.id) == [fresh.id], "rated and older shows leave quietly")
        #expect(HomeSections.stillRinging(attended, keeping: [rated.id], today: today).count == 2,
                "a card just rated stays for its Kept. beat")
        #expect(!ringing.contains { $0.id == old.id })
        await phone.sync.shutdown()
    }

    @Test func showNumbersCountAttendedShowsOldestFirst() throws {
        let phone = try Device(user: UUID(), backend: FakeBackend())
        let today = ShowDay.today()
        let second = try phone.store.addManual(title: "B", venueName: nil, city: nil, date: today.adding(days: -10), status: .attended)
        let first = try phone.store.addManual(title: "A", venueName: nil, city: nil, date: today.adding(days: -100), status: .attended)
        let upcoming = try phone.store.addManual(title: "C", venueName: nil, city: nil, date: today.adding(days: 10), status: .going)
        #expect(phone.store.showNumber(for: first) == 1)
        #expect(phone.store.showNumber(for: second) == 2)
        #expect(phone.store.showNumber(for: upcoming) == nil, "upcoming shows aren't in the count yet")
        #expect(StampOverlay.line(for: upcoming, store: phone.store) == "10 days to go.")
        #expect(StampOverlay.line(for: second, store: phone.store) == "Show #2.")
    }
}

/// M4: local results render synchronously; remote results stream in below without moving them.
@MainActor
@Suite("Search controller", .serialized)
struct SearchControllerTests {
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func localFirstThenRemoteBelow() async throws {
        let backend = FakeBackend()
        let phone = try Device(user: UUID(), backend: backend)
        let mine = try phone.store.addManual(title: "Fontaines D.C.", venueName: "Brixton Academy", city: "London",
                                             date: ShowDay.today().adding(days: -40), status: .attended)
        let remote = Catalog.show("Fontana", days: 15, venue: "Lexington")
        await backend.setResults([remote])

        let controller = SearchController(store: phone.store)
        await controller.start()
        controller.query = "fonta"
        #expect(controller.rows.first?.entryID == mine.id, "your own show answers before the network does")
        #expect(controller.rows.first?.group == .yours)

        await waitUntil { controller.phase == .loaded }
        #expect(controller.rows.first?.entryID == mine.id, "the local row didn't move")
        #expect(controller.rows.map(\.id).contains(remote.eventID), "the remote result joined below")
        #expect(!controller.isFetching)
        await phone.sync.shutdown()
    }

    @Test func choosingAddsAndTheDateDecides() async throws {
        let backend = FakeBackend()
        let phone = try Device(user: UUID(), backend: backend)
        let past = Catalog.show("Radiohead", days: -3000, venue: "Heaton Park", songs: 24)
        await backend.setResults([past])
        let controller = SearchController(store: phone.store)
        await controller.start()
        controller.query = "radiohead"
        await waitUntil { controller.phase == .loaded }
        let row = try #require(controller.rows.first { $0.id == past.eventID })
        #expect(row.group == .alreadyBeen)
        #expect(row.songCount == 24)
        guard case let .added(entry) = controller.choose(row) else {
            Issue.record("expected an add")
            return
        }
        #expect(entry.status == .attended)
        guard case let .open(id) = controller.choose(row) else {
            Issue.record("a show you have opens instead of adding twice")
            return
        }
        #expect(id == entry.id)
        // The result was stamped into the local catalog: offline, it's still found.
        await backend.setOnline(false)
        let again = SearchController(store: phone.store)
        await again.start()
        again.query = "radio"
        #expect(again.rows.contains { $0.id == past.eventID })
        await phone.sync.shutdown()
    }

    @Test func offlineSearchSaysSoQuietly() async throws {
        let backend = FakeBackend()
        await backend.setOnline(false)
        let phone = try Device(user: UUID(), backend: backend)
        let controller = SearchController(store: phone.store)
        await controller.start()
        controller.query = "anyone"
        await waitUntil { controller.phase == .offline }
        #expect(controller.phase == .offline)
        await phone.sync.shutdown()
    }

    @Test func aPastedLinkIsStrippedBeforeItLeaves() async throws {
        let backend = FakeBackend()
        let phone = try Device(user: UUID(), backend: backend)
        let show = Catalog.show("Wet Leg", days: 23)
        await backend.setLinkResults([show])
        let controller = SearchController(store: phone.store)
        controller.paste(URL(string: "https://www.ticketmaster.com/wet-leg/event/1F00?utm_source=mail&email=x#seat")!)
        await waitUntil { !controller.linkRows.isEmpty }
        #expect(controller.linkRows.first?.id == show.eventID)
        let sent = await backend.resolvedURLs
        #expect(sent.map(\.absoluteString) == ["https://www.ticketmaster.com/wet-leg/event/1F00"], "no query string leaves the phone")
        await phone.sync.shutdown()
    }
}
