import SwiftUI

// MARK: - Type helpers

struct Kicker: View {
    let text: String
    var color: Color = Ink.dim
    var size: CGFloat = 11

    init(_ text: String, color: Color = Ink.dim, size: CGFloat = 11) {
        self.text = text
        self.color = color
        self.size = size
    }

    var body: some View {
        Text(text.uppercased())
            .font(Typeface.kicker(size))
            .tracking(size * 0.2)
            .foregroundStyle(color)
    }
}

// MARK: - Buttons

/// Tactile press: slight shrink + spring back.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// The primary call to action. Ember capsule, black type.
struct EmberButton: View {
    let title: String
    var systemImage: String?
    var fullWidth = false
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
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
            .frame(height: 54)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Ink.ember, in: Capsule())
            .shadow(color: Ink.ember.opacity(0.45), radius: 18, y: 6)
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
    }
}

struct GhostButton: View {
    let title: String
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .bold).width(.condensed))
                .foregroundStyle(Ink.paper)
                .padding(.horizontal, 20)
                .frame(height: 50)
                .overlay(Capsule().strokeBorder(Ink.paper.opacity(0.28), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

// MARK: - Texture & art

/// Film-grain overlay so gradients feel printed, not rendered. Deterministic, so no shimmer.
struct Grain: View {
    var opacity: Double = 0.07

    var body: some View {
        Canvas { ctx, size in
            var rng = SplitMix(seed: 0xA57)
            let count = Int(size.width * size.height / 90)
            for _ in 0..<count {
                let x = Double(rng.next() % 10_000) / 10_000 * size.width
                let y = Double(rng.next() % 10_000) / 10_000 * size.height
                let a = Double(rng.next() % 100) / 100
                ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.white.opacity(a)))
            }
        }
        .opacity(opacity)
        .blendMode(.overlay)
        .allowsHitTesting(false)
        .drawingGroup()
    }
}

struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// A show's "poster": stage-light gradient seeded by its name, grain, and a giant ghosted
/// initial as typographic texture. No images, no network, always the same per show.
struct PosterArt: View {
    let seed: String
    var showGlyph = true

    var body: some View {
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
    }
}

/// "DEC / 14" calendar block for list rows.
struct DateBlock: View {
    let day: ShowDay
    var showYear = false

    var body: some View {
        let date = day.date(hour: 12)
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
                    .foregroundStyle(Ink.faint)
            }
        }
        .frame(width: 52)
    }
}

/// Animated equalizer for empty states — the room before the band walks on.
struct EqualizerBars: View {
    var bars = 7
    var color: Color = Ink.ember

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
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

/// Live, ticking countdown. Digits roll with numeric content transitions.
struct CountdownDigits: View {
    let start: ShowDay
    let end: ShowDay?
    var size: CGFloat = 54
    var showSeconds = true

    var body: some View {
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
                .accessibilityLabel("\(c.days) days, \(c.hours) hours until the show")
            } else {
                let display = CountdownDisplay.make(start: start, end: end, now: ctx.date)
                HStack(alignment: .center, spacing: 10) {
                    PulsingDot()
                    Text(display.headline.value + (display.headline.unit.isEmpty ? "" : " " + display.headline.unit))
                        .font(Typeface.display(size * 0.9))
                        .foregroundStyle(Ink.paper)
                }
            }
        }
    }

    private func unit(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number.precision(.integerLength(2...)))
                .font(Typeface.numerals(size))
                .foregroundStyle(Ink.paper)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: value)
            Text(label)
                .font(Typeface.kicker(9))
                .tracking(1.8)
                .foregroundStyle(Ink.dim)
        }
    }
}

struct PulsingDot: View {
    @State private var on = false
    var body: some View {
        Circle()
            .fill(Ink.ember)
            .frame(width: 12, height: 12)
            .shadow(color: Ink.ember, radius: on ? 10 : 2)
            .scaleEffect(on ? 1.15 : 0.85)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

/// Hairline rule, editorial style.
struct Rule: View {
    var body: some View {
        Rectangle().fill(Ink.hairline).frame(height: 1)
    }
}

extension ShowDay {
    var longText: String { date(hour: 12).formatted(.dateTime.weekday(.wide).month(.wide).day().year()) }
    var shortText: String { date(hour: 12).formatted(.dateTime.month(.abbreviated).day().year()) }
}
