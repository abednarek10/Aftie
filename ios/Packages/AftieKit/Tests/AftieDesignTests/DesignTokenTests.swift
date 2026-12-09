import CoreGraphics
import Foundation
import Testing
@testable import AftieDesign

@Suite("Colour tokens")
struct ColourTokenTests {
    private func onNight(_ alpha: Double) -> Double {
        Contrast.ratio(InkSpec.paper.over(InkSpec.night, alpha: alpha), InkSpec.night)
    }

    @Test func faintWasFailingAndNowPassesForLargeText() {
        #expect(onNight(0.32) < 3.0, "the old 32% faint failed WCAG even for large text")
        #expect(InkSpec.faintAlpha == 0.40)
        #expect(onNight(InkSpec.faintAlpha) >= 3.0, "faint must pass for large text and non-text UI")
    }

    @Test func bodyTextTokensPassAA() {
        #expect(onNight(InkSpec.dimAlpha) >= 4.5)
        #expect(Contrast.ratio(InkSpec.ember, InkSpec.night) >= 4.5)
        #expect(Contrast.ratio(InkSpec.paper, InkSpec.night) >= 7)
    }

    @Test func paperStubInks() {
        #expect(Contrast.ratio(InkSpec.carbon, InkSpec.paper) >= 7)
        #expect(Contrast.ratio(InkSpec.emberInk, InkSpec.paper) >= 4.5)
        #expect(Contrast.ratio(InkSpec.ember, InkSpec.paper) < 3, "plain ember on paper is why emberInk exists")
    }

    @Test func hexParsing() {
        #expect(InkSpec.RGB(hex: 0xFF0000) == InkSpec.RGB(1, 0, 0))
    }

    @Test func posterHashIsStable() {
        // FNV-1a must never change: it decides every show's colours on every device.
        #expect(Poster.hash("") == 0xcbf29ce484222325)
        #expect(Poster.hash("Phish") == Poster.hash("phish"))
        #expect(Poster.hash("Phish") != Poster.hash("Wet Leg"))
    }
}

@Suite("Type scale")
struct TypeScaleTests {
    @Test func everyTokenHasASaneSpec() {
        for token in TypeToken.allCases {
            #expect(token.spec.size >= 9, "\(token)")
            #expect(token.spec.maxScale >= 1, "\(token)")
        }
    }

    @Test func tableMatchesDesignSpec() {
        #expect(TypeToken.displayL.spec == .init(size: 64, face: .display, relativeTo: .largeTitle, maxScale: 1.4))
        #expect(TypeToken.headlineM.spec.size == 22)
        #expect(TypeToken.serifM.spec.relativeTo == .body)
        #expect(TypeToken.kickerS.spec.size == 9)
    }

    @Test func clampsGrowthButNotShrinkage() {
        #expect(TypeToken.displayXXL.clamped(300) == 150, "the wordmark never grows")
        #expect(TypeToken.displayL.clamped(200) == 64 * 1.4)
        #expect(TypeToken.serifM.clamped(30) == 30)
        #expect(TypeToken.serifM.clamped(15) == 15, "smaller text settings still shrink")
    }

    @Test func onlyKickersTrackAndUppercase() {
        #expect(TypeToken.kicker.tracking(at: 10) == 2)
        #expect(TypeToken.kicker.isUppercased)
        #expect(TypeToken.headlineL.tracking(at: 28) == 0)
        #expect(!TypeToken.numeralsM.isUppercased)
    }
}

@Suite("Motion and haptics")
struct MotionTests {
    @Test func timingTokens() {
        #expect([Motion.instant, Motion.quick, Motion.base, Motion.slow, Motion.ceremony] == [0.1, 0.2, 0.35, 0.6, 1.2])
    }

    @Test func policy() {
        let full = MotionPolicy(reduceMotion: false, lowPower: false)
        #expect(full.animatesTransitions && full.animatesAmbient && full.showsGrain && full.rollsNumbers)
        let reduced = MotionPolicy(reduceMotion: true, lowPower: false)
        #expect(!reduced.animatesTransitions && !reduced.animatesAmbient && reduced.showsGrain && !reduced.rollsNumbers)
        let lowPower = MotionPolicy(reduceMotion: false, lowPower: true)
        #expect(!lowPower.animatesAmbient && !lowPower.showsGrain && lowPower.rollsNumbers)
    }

    @Test func faderSweepsAcrossOncePerPeriod() {
        let p = Motion.faderPeriod
        #expect(FaderMath.sweep(at: 0, period: p).start == -FaderMath.segmentWidth)
        let mid = FaderMath.sweep(at: p / 2, period: p).start
        #expect(abs(mid - 0.35) < 1e-9)
        var last = -Double.infinity
        for i in 0..<100 {
            let s = FaderMath.sweep(at: Double(i) / 100 * p, period: p).start
            #expect(s >= last)
            last = s
        }
        #expect(abs(FaderMath.sweep(at: p * 3 + 0.1, period: p).start - FaderMath.sweep(at: 0.1, period: p).start) < 1e-9)
        #expect(FaderMath.clamp(1.7) == 1 && FaderMath.clamp(-1) == 0)
    }

    @Test func hapticPatterns() {
        let drop = HapticPattern.drop
        #expect(drop.events.prefix(3).map(\.time) == [0, 0.12, 0.24])
        #expect(drop.events.prefix(3).map(\.sharpness) == [0.4, 0.6, 0.9])
        #expect(abs(drop.duration - 0.66) < 1e-9)
        #expect(HapticPattern.holdRamp.ramp == HapticPattern.Ramp(from: 0.2, to: 1.0, duration: 1.5))
        #expect(Set(Haptic.allCases.map(\.rawValue)).count == Haptic.allCases.count)
    }
}

@Suite("Stub and grain")
struct StubAndGrainTests {
    @Test func notchesAreCutOutOfTheStub() {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 88)
        let shape = StubShape()
        let path = shape.path(in: rect)
        let x = shape.tearX(in: rect)
        #expect(abs(x - 78) < 0.001, "26% of the width")
        #expect(path.contains(CGPoint(x: 150, y: 44)), "body is solid")
        #expect(path.contains(CGPoint(x: 20, y: 44)), "tear-off is solid")
        #expect(!path.contains(CGPoint(x: x, y: 3)), "top notch is cut out")
        #expect(!path.contains(CGPoint(x: x, y: 85)), "bottom notch is cut out")
        #expect(path.contains(CGPoint(x: x, y: 44)), "the stub is still one piece between the notches")
        #expect(!path.contains(CGPoint(x: 1, y: 1)), "corners are rounded")
    }

    @Test func fixedTearWidth() {
        let rect = CGRect(x: 10, y: 0, width: 400, height: 88)
        #expect(StubShape(tearWidth: 92).tearX(in: rect) == 102)
    }

    @Test func grainTileIsDeterministicAndSparse() {
        let a = GrainTile.pixels(side: 64, seed: 7)
        #expect(a == GrainTile.pixels(side: 64, seed: 7))
        #expect(a.count == 64 * 64 * 4)
        let specks = stride(from: 3, to: a.count, by: 4).filter { a[$0] > 0 }.count
        let ratio = Double(specks) / Double(64 * 64)
        #expect(ratio > 0.002 && ratio < 0.03, "about one pixel in 90")
        #expect(GrainTile.make(side: 32, seed: 1)?.width == 32)
    }

    @Test func stubSpeech() {
        let s = StubSpeech.label(number: 48, title: "Wet Leg", place: "O2 Academy Brixton, London", dateText: "Friday 14 March 2026",
                                 rating: 9, earned: nil, upcoming: false)
        #expect(s == "Show 48. Wet Leg at O2 Academy Brixton, London. Friday 14 March 2026. Rated 4 and a half out of 5.")
        let u = StubSpeech.label(number: nil, title: "Phish", place: nil, dateText: "Sunday 3 January 2027", rating: nil,
                                 earned: "festival", upcoming: true)
        #expect(u == "Phish. Coming up Sunday 3 January 2027. Festival.")
    }
}
