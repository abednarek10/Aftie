import Foundation
import Testing
@testable import AftieCore

@Suite("Rating meter")
struct RatingMeterMathTests {
    @Test func tapSetsWholeBarsAndTappingTheSameBarClears() {
        #expect(RatingMeterMath.tap(bar: 4, current: nil) == 8)
        #expect(RatingMeterMath.tap(bar: 4, current: 7) == 8)
        #expect(RatingMeterMath.tap(bar: 4, current: 8) == nil)
        #expect(RatingMeterMath.tap(bar: 1, current: 8) == 2)
        #expect(RatingMeterMath.tap(bar: 9, current: nil) == 10, "out-of-range bars clamp")
    }

    @Test func barsUnderAPoint() {
        #expect(RatingMeterMath.bar(atFraction: 0) == 1)
        #expect(RatingMeterMath.bar(atFraction: 0.19) == 1)
        #expect(RatingMeterMath.bar(atFraction: 0.21) == 2)
        #expect(RatingMeterMath.bar(atFraction: 1) == 5)
    }

    @Test func dragPicksHalves() {
        #expect(RatingMeterMath.value(atFraction: 0) == 1, "never zero: a drag always means something")
        #expect(RatingMeterMath.value(atFraction: 0.05) == 1)
        #expect(RatingMeterMath.value(atFraction: 0.86) == 9)
        #expect(RatingMeterMath.value(atFraction: 1.4) == 10)
    }

    @Test func voiceOverStepsByHalves() {
        #expect(RatingMeterMath.increment(nil) == 1)
        #expect(RatingMeterMath.increment(10) == 10)
        #expect(RatingMeterMath.decrement(1) == nil)
        #expect(RatingMeterMath.decrement(7) == 6)
        #expect(RatingMeterMath.accessibilityDefault == 6)
    }

    @Test func labelsFollowTheCopyDeck() {
        #expect(RatingMeterMath.label(8) == "4 of 5")
        #expect(RatingMeterMath.label(9) == "4 and a half of 5")
        #expect(RatingMeterMath.label(1) == "Half of 5")
        #expect(RatingMeterMath.label(nil) == nil)
    }
}

@Suite("Copy deck")
struct CopyTests {
    private func day(_ s: String) -> ShowDay { ShowDay(iso: s)! }

    @Test func countdownLineByDistance() {
        let today = day("2026-12-09")
        #expect(Copy.countdownLine(start: day("2027-02-01"), today: today) == "54 days out. Ticket's in.")
        #expect(Copy.countdownLine(start: day("2026-12-21"), today: today) == "12 days. Start pacing yourself.")
        #expect(Copy.countdownLine(start: day("2026-12-12"), today: today).hasPrefix("This week. "))
        #expect(Copy.countdownLine(start: day("2026-12-10"), today: today) == "Tomorrow. Charge your phone, not your expectations.")
        #expect(Copy.countdownLine(start: today, today: today) == "TONIGHT. Doors ~8pm.")
        #expect(Copy.countdownLine(start: today, today: today, doors: "7:00") == "TONIGHT. Doors 7:00.")
    }

    @Test func stampLines() {
        #expect(Copy.stamp(daysToGo: 12, showNumber: nil) == "12 days to go.")
        #expect(Copy.stamp(daysToGo: 1, showNumber: nil) == "1 day to go.")
        #expect(Copy.stamp(daysToGo: 0, showNumber: nil) == "Tonight.")
        #expect(Copy.stamp(daysToGo: nil, showNumber: 48) == "Show #48.")
    }

    @Test func addAndShowStrings() {
        #expect(Copy.Add.byHand("wet leg") == "Add \"wet leg\" by hand")
        #expect(Copy.Add.noResults("zz") == "No dates found for \"zz\". Add it by hand in four taps.")
        #expect(Copy.nextUp(artist: "Fontaines D.C.", days: 12) == "Next up: Fontaines D.C., 12 days.")
        #expect(Copy.nextUp(artist: nil, days: nil) == "Who are you seeing next?")
        #expect(Copy.phaseKicker(.recap) == "Fresh memory")
        #expect(Copy.showCount(1) == "1 show")
        #expect(Copy.masthead(count: 212) == "No. 212")
    }

    @Test func noExclamationMarksAnywhere() {
        let all = [Copy.UpNextEmpty.title, Copy.UpNextEmpty.body, Copy.FirstNight.body, Copy.Add.hint, Copy.Add.offline,
                   Copy.Add.failed, Copy.Recap.placeholder, Copy.Show.doorsFootnote] + Copy.Settings.privacy
        #expect(all.allSatisfy { !$0.contains("!") }, "VOICE: short declaratives, no exclamation marks")
    }
}

@Suite("Day numbers")
struct DayNumberTests {
    @Test func matchesCalendarArithmetic() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        #expect(ShowDay(iso: "1970-01-01")!.dayNumber == 0)
        let pairs = [("1997-08-16", "2026-12-09"), ("2024-02-28", "2024-03-01"), ("2026-12-31", "2027-01-02")]
        for (a, b) in pairs {
            let x = ShowDay(iso: a)!, y = ShowDay(iso: b)!
            #expect(y.dayNumber - x.dayNumber == x.days(until: y, calendar: cal))
        }
    }
}
