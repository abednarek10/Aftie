import AftieCore
import SwiftUI

// MARK: - Type helpers

/// Small, tracked-out caps ("UP NEXT", "FESTIVAL").
public struct Kicker: View {
    let text: String
    var color: Color
    var size: CGFloat

    public init(_ text: String, color: Color = Ink.dim, size: CGFloat = 11) {
        self.text = text
        self.color = color
        self.size = size
    }

    public var body: some View {
        Text(text.uppercased())
            .font(Typeface.kicker(size))
            .tracking(size * 0.2)
            .foregroundStyle(color)
    }
}

// MARK: - Buttons

/// Tactile press: slight shrink + spring back (*Press* in the motion vocabulary).
public struct PressableStyle: ButtonStyle {
    var scale: CGFloat

    public init(scale: CGFloat = 0.96) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The primary call to action. Ember capsule, black type.
public struct EmberButton: View {
    let title: String
    var systemImage: String?
    var fullWidth: Bool
    let action: () -> Void

    @State private var taps = 0

    public init(title: String, systemImage: String? = nil, fullWidth: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.fullWidth = fullWidth
        self.action = action
    }

    public var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 15, weight: .black)) }
                Text(title).font(.system(size: 17, weight: .heavy).width(.condensed))
            }
            .foregroundStyle(Ink.night)
            .padding(.horizontal, 22)
            .frame(minHeight: 54)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Ink.ember, in: Capsule())
            .shadow(color: Ink.ember.opacity(0.45), radius: 18, y: 6)
        }
        .buttonStyle(PressableStyle())
        .haptic(.primary, trigger: taps)
    }
}

public struct GhostButton: View {
    let title: String
    let action: () -> Void
    @State private var taps = 0

    public init(title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .bold).width(.condensed))
                .foregroundStyle(Ink.paper)
                .padding(.horizontal, 20)
                .frame(minHeight: 50)
                .overlay(Capsule().strokeBorder(Ink.paper.opacity(0.28), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .haptic(.secondary, trigger: taps)
    }
}

// MARK: - Art

/// A show's "poster": stage-light gradient seeded by its name, grain, and a giant ghosted
/// initial as typographic texture. No images, no network, always the same per show.
public struct PosterArt: View {
    let seed: String
    var showGlyph: Bool

    public init(seed: String, showGlyph: Bool = true) {
        self.seed = seed
        self.showGlyph = showGlyph
    }

    public var body: some View {
        let poster = Poster(seed: seed)
        ZStack {
            poster.background
            if showGlyph {
                GeometryReader { geo in
                    Text(String(seed.prefix(1)).uppercased())
                        .font(Typeface.display(geo.size.height * 1.1))
                        .foregroundStyle(.white.opacity(0.06))
                        .offset(x: geo.size.width * 0.38, y: -geo.size.height * 0.12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .clipped()
            }
            Grain()
        }
        .accessibilityHidden(true)
    }
}

/// "DEC / 14" calendar block for list rows. At accessibility sizes it becomes an inline date.
public struct DateBlock: View {
    let day: ShowDay
    var showYear: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(day: ShowDay, showYear: Bool = false) {
        self.day = day
        self.showYear = showYear
    }

    public var body: some View {
        let date = day.date(hour: 12)
        if dynamicTypeSize.isAccessibilitySize {
            Text(date.formatted(.dateTime.day().month(.abbreviated).year()))
                .type(.kicker)
                .foregroundStyle(Ink.ember)
        } else {
            VStack(spacing: 0) {
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(Typeface.kicker(10))
                    .tracking(1.5)
                    .foregroundStyle(Ink.ember)
                Text(date.formatted(.dateTime.day()))
                    .font(Typeface.numerals(30))
                    .foregroundStyle(Ink.paper)
                if showYear {
                    Text(date.formatted(.dateTime.year()))
                        .font(Typeface.kicker(9))
                        .foregroundStyle(Ink.dim)
                }
            }
            .frame(width: 52)
        }
    }
}

/// Animated equalizer for empty states: the room before the band walks on.
/// Freezes on its first frame under Reduce Motion or Low Power Mode.
public struct EqualizerBars: View {
    var bars: Int
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(bars: Int = 7, color: Color = Ink.ember) {
        self.bars = bars
        self.color = color
    }

    public var body: some View {
        let policy = MotionPolicy.current(reduceMotion: reduceMotion)
        TimelineView(.animation(minimumInterval: nil, paused: !policy.animatesAmbient)) { ctx in
            let t = policy.animatesAmbient ? ctx.date.timeIntervalSinceReferenceDate : 0.6
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<bars, id: \.self) { i in
                    let phase = Double(i) * 0.9
                    let h = 0.25 + 0.75 * abs(sin(t * (1.4 + Double(i % 3) * 0.35) + phase))
                    Capsule()
                        .fill(color.opacity(0.35 + 0.65 * h))
                        .frame(width: 6, height: 54 * h)
                }
            }
            .frame(height: 54, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// Live, ticking countdown. Digits roll with numeric content transitions (*Roll*).
public struct CountdownDigits: View {
    let start: ShowDay
    let end: ShowDay?
    var size: CGFloat
    var showSeconds: Bool

    public init(start: ShowDay, end: ShowDay?, size: CGFloat = 54, showSeconds: Bool = true) {
        self.start = start
        self.end = end
        self.size = size
        self.showSeconds = showSeconds
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let target = ShowLifecycle.doors(on: start)
            if let c = Countdown.until(target, from: ctx.date), ShowDay(ctx.date) < start {
                HStack(alignment: .firstTextBaseline, spacing: size * 0.22) {
                    unit(c.days, "DAYS")
                    unit(c.hours, "HRS")
                    unit(c.minutes, "MIN")
                    if showSeconds { unit(c.seconds, "SEC") }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CountdownSpeech.label(c))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("countdown.digits")
            } else {
                let display = CountdownDisplay.make(start: start, end: end, now: ctx.date)
                HStack(alignment: .center, spacing: 10) {
                    PulsingDot()
                    Text(display.headline.value + (display.headline.unit.isEmpty ? "" : " " + display.headline.unit))
                        .font(Typeface.display(size * 0.9))
                        .foregroundStyle(Ink.paper)
                }
                .accessibilityIdentifier("countdown.digits")
            }
        }
    }

    private func unit(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number.precision(.integerLength(2...)))
                .font(Typeface.numerals(size))
                .foregroundStyle(Ink.paper)
                .contentTransition(.numericText(countsDown: true))
                .animation(Motion.roll, value: value)
            Text(label)
                .font(Typeface.kicker(9))
                .tracking(1.8)
                .foregroundStyle(Ink.dim)
        }
    }
}

public struct PulsingDot: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        let animates = MotionPolicy.current(reduceMotion: reduceMotion).animatesAmbient
        Circle()
            .fill(Ink.ember)
            .frame(width: 12, height: 12)
            .shadow(color: Ink.ember, radius: on ? 10 : 2)
            .scaleEffect(on ? 1.15 : 0.85)
            .animation(animates ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : nil, value: on)
            .onAppear { if animates { on = true } }
            .accessibilityHidden(true)
    }
}

/// Hairline rule, editorial style.
public struct Rule: View {
    public init() {}

    public var body: some View {
        Rectangle().fill(Ink.hairline).frame(height: 1).accessibilityHidden(true)
    }
}
