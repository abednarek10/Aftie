import AftieCore
import Foundation
import Testing
@testable import Aftie

private let nyc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func day(_ s: String) -> ShowDay { ShowDay(iso: s)! }

@Suite("ShowDay")
struct ShowDayTests {
    @Test func parsesAndFormatsISO() {
        #expect(day("2026-11-12").iso == "2026-11-12")
        #expect(ShowDay(iso: "2026-13-01") == nil)
        #expect(ShowDay(iso: "nope") == nil)
    }

    @Test func ordersAndCounts() {
        #expect(day("2026-11-12") < day("2026-11-13"))
        #expect(day("2026-12-31").days(until: day("2027-01-02"), calendar: nyc) == 2)
        #expect(day("2026-03-07").adding(days: 2, calendar: nyc) == day("2026-03-09")) // across DST
    }

    @Test func codableAsBareString() throws {
        let data = try JSONEncoder().encode(day("2017-07-01"))
        #expect(String(data: data, encoding: .utf8) == "\"2017-07-01\"")
        #expect(try JSONDecoder().decode(ShowDay.self, from: data) == day("2017-07-01"))
    }
}

@Suite("Lifecycle")
struct LifecycleTests {
    @Test func promotesTheDayAfterAShow() {
        #expect(!ShowLifecycle.shouldPromote(status: .going, start: day("2026-11-12"), end: nil, today: day("2026-11-12")))
        #expect(ShowLifecycle.shouldPromote(status: .going, start: day("2026-11-12"), end: nil, today: day("2026-11-13")))
        #expect(!ShowLifecycle.shouldPromote(status: .attended, start: day("2026-11-01"), end: nil, today: day("2026-11-13")))
    }

    @Test func festivalsPromoteAfterTheLastDay() {
        let s = day("2026-06-26"), e = day("2026-06-28")
        #expect(!ShowLifecycle.shouldPromote(status: .going, start: s, end: e, today: day("2026-06-28")))
        #expect(ShowLifecycle.shouldPromote(status: .going, start: s, end: e, today: day("2026-06-29")))
    }

    @Test func phases() {
        let today = day("2026-11-12")
        func p(_ status: EntryStatus, _ start: String, _ end: String? = nil, recapped: Bool = false) -> ShowPhase {
            ShowLifecycle.phase(status: status, start: day(start), end: end.map(day), isRecapped: recapped, today: today, calendar: nyc)
        }
        #expect(p(.going, "2027-03-01") == .going)
        #expect(p(.going, "2026-12-01") == .countdown)
        #expect(p(.going, "2026-11-12") == .dayOf)
        #expect(p(.going, "2026-11-11", "2026-11-13") == .dayOf)
        #expect(p(.going, "2026-11-10") == .recap)        // not yet promoted, but it happened
        #expect(p(.attended, "2026-11-10") == .recap)
        #expect(p(.attended, "2026-11-10", recapped: true) == .archive)
    }
}

@Suite("Countdown")
struct CountdownTests {
    @Test func breaksDownInterval() {
        let now = Date(timeIntervalSince1970: 0)
        let days: TimeInterval = 2 * 86_400
        let hours: TimeInterval = 3 * 3_600
        let minutes: TimeInterval = 4 * 60
        let offset: TimeInterval = days + hours + minutes + 5
        let c = Countdown.until(now.addingTimeInterval(offset), from: now)
        #expect(c == Countdown(days: 2, hours: 3, minutes: 4, seconds: 5))
        #expect(Countdown.until(now, from: now) == nil)
    }

    @Test func displayStates() {
        let start = day("2026-11-20")
        let doors = ShowLifecycle.doors(on: start, calendar: nyc)

        let backOff: TimeInterval = -(3 * 86_400 + 5 * 3_600)
        let farOut = CountdownDisplay.make(start: start, end: nil, now: doors.addingTimeInterval(backOff), calendar: nyc)
        #expect(farOut == .days(3, hours: 5))
        #expect(farOut.headline.value == "3")

        let lastDayMorning = CountdownDisplay.make(start: start, end: nil, now: doors.addingTimeInterval(-10 * 3_600), calendar: nyc)
        if case .tonight = lastDayMorning {} else { Issue.record("expected tonight, got \(lastDayMorning)") }

        let dayBefore = CountdownDisplay.make(start: start, end: nil, now: doors.addingTimeInterval(-26 * 3_600), calendar: nyc)
        #expect(dayBefore == .days(1, hours: 2))

        let after = CountdownDisplay.make(start: start, end: nil, now: doors.addingTimeInterval(30 * 3_600), calendar: nyc)
        #expect(after == .done)

        let fest = CountdownDisplay.make(start: day("2026-06-26"), end: day("2026-06-28"),
                                         now: day("2026-06-27").date(hour: 15, calendar: nyc), calendar: nyc)
        #expect(fest == .festivalDay(2, of: 3))
    }
}

@Suite("Widget snapshot")
struct WidgetSnapshotTests {
    @Test func rollsOverToTheNextShowAfterOneEnds() {
        let a = WidgetSnapshot.NextShow(id: UUID(), title: "A", venue: nil, city: nil, startsOn: day("2026-11-12"), endsOn: nil)
        let b = WidgetSnapshot.NextShow(id: UUID(), title: "B", venue: nil, city: nil, startsOn: day("2026-11-20"), endsOn: nil)
        let snap = WidgetSnapshot(upcoming: [a, b], attendedCount: 3)
        #expect(snap.featured(at: day("2026-11-12").date(hour: 23, calendar: nyc), calendar: nyc)?.title == "A")
        #expect(snap.featured(at: day("2026-11-13").date(hour: 1, calendar: nyc), calendar: nyc)?.title == "B")
        #expect(snap.featured(at: day("2026-12-01").date(hour: 1, calendar: nyc), calendar: nyc) == nil)
    }
}
