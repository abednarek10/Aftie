import Foundation
import Testing
@testable import AftieCore

@Suite("Rating scale")
struct RatingScaleTests {
    @Test func barsInHalfSteps() {
        #expect(RatingScale.bars(nil) == [.empty, .empty, .empty, .empty, .empty])
        #expect(RatingScale.bars(1) == [.half, .empty, .empty, .empty, .empty])
        #expect(RatingScale.bars(9) == [.full, .full, .full, .full, .half])
        #expect(RatingScale.bars(10) == [.full, .full, .full, .full, .full])
        #expect(RatingScale.bars(14) == RatingScale.bars(10), "out-of-range values clamp")
    }

    @Test func displayAndSpeech() {
        #expect(RatingScale.display(9) == "4.5")
        #expect(RatingScale.display(8) == "4")
        #expect(RatingScale.display(1) == "0.5")
        #expect(RatingScale.spoken(9) == "4 and a half out of 5")
        #expect(RatingScale.spoken(8) == "4 out of 5")
        #expect(RatingScale.spoken(1) == "Half out of 5")
    }

    @Test func stubNumbersArePadded() {
        #expect(StubNumber.format(48) == "048")
        #expect(StubNumber.format(1) == "001")
        #expect(StubNumber.format(1234) == "1234")
    }
}

@Suite("Countdown speech")
struct CountdownSpeechTests {
    @Test func roundsToTheMinuteAndPluralises() {
        #expect(CountdownSpeech.label(Countdown(days: 12, hours: 4, minutes: 9, seconds: 31)) == "12 days, 4 hours until the show")
        #expect(CountdownSpeech.label(Countdown(days: 1, hours: 1, minutes: 0, seconds: 0)) == "1 day, 1 hour until the show")
        #expect(CountdownSpeech.label(Countdown(days: 0, hours: 3, minutes: 1, seconds: 59)) == "3 hours, 1 minute until the show")
        #expect(CountdownSpeech.label(Countdown(days: 0, hours: 0, minutes: 7, seconds: 2)) == "7 minutes until the show")
    }
}

@Suite("ShowDay in the package")
struct PackageShowDayTests {
    @Test func roundTripsAndFormats() {
        let d = ShowDay(iso: "2026-03-14")!
        #expect(d.iso == "2026-03-14")
        #expect(!d.longText.isEmpty)
        #expect(d.shortText.contains("2026"))
    }
}
