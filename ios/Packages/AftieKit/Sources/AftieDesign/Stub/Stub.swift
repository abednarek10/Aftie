import AftieCore
import Foundation
import SwiftUI

/// The ticket-stub outline (DESIGN §5.4): a rounded rectangle with two semicircle notches cut
/// from the top and bottom edges where the tear-off meets the body.
public struct StubShape: Shape {
    public var cornerRadius: CGFloat
    public var notchRadius: CGFloat
    /// Distance of the perforation from the leading edge. nil = 26% of the width.
    public var tearWidth: CGFloat?

    public static let tearFraction: CGFloat = 0.26

    public init(cornerRadius: CGFloat = 14, notchRadius: CGFloat = 9, tearWidth: CGFloat? = nil) {
        self.cornerRadius = cornerRadius
        self.notchRadius = notchRadius
        self.tearWidth = tearWidth
    }

    /// (cos, sin) of the i-th of `steps` points along a half turn.
    static func unitArc(_ i: Int, of steps: Int) -> (CGFloat, CGFloat) {
        let t: Double = Double.pi * Double(i) / Double(steps)
        let c: Double = cos(t)
        let s: Double = sin(t)
        return (CGFloat(c), CGFloat(s))
    }

    /// x of the perforation (the notch centres) in `rect`.
    public func tearX(in rect: CGRect) -> CGFloat {
        rect.minX + (tearWidth ?? rect.width * Self.tearFraction)
    }

    public func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)
        let n = min(notchRadius, rect.height / 4)
        let x = tearX(in: rect)
        let steps = 12
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        // Top edge, dipping into the top notch.
        p.addLine(to: CGPoint(x: x - n, y: rect.minY))
        for i in 1...steps {
            let (c, s) = Self.unitArc(i, of: steps)
            p.addLine(to: CGPoint(x: x - n * c, y: rect.minY + n * s))
        }
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        // Bottom edge (right to left), rising into the bottom notch.
        p.addLine(to: CGPoint(x: x + n, y: rect.maxY))
        for i in 1...steps {
            let (c, s) = Self.unitArc(i, of: steps)
            p.addLine(to: CGPoint(x: x + n * c, y: rect.maxY - n * s))
        }
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

/// The vertical tear line joining the two notches. Stroke it dashed in `Ink.perforation`.
public struct StubPerforation: Shape {
    public var notchRadius: CGFloat
    public var tearWidth: CGFloat?

    public init(notchRadius: CGFloat = 9, tearWidth: CGFloat? = nil) {
        self.notchRadius = notchRadius
        self.tearWidth = tearWidth
    }

    public func path(in rect: CGRect) -> Path {
        let x = StubShape(notchRadius: notchRadius, tearWidth: tearWidth).tearX(in: rect)
        let n = min(notchRadius, rect.height / 4)
        var p = Path()
        p.move(to: CGPoint(x: x, y: rect.minY + n + 3))
        p.addLine(to: CGPoint(x: x, y: rect.maxY - n - 3))
        return p
    }

    public static let style = StrokeStyle(lineWidth: 1, dash: [3, 4])
}

/// A show as a ticket stub: the archive row (DESIGN §5.4).
///
/// Tear-off: "No." over the Show number and the date (attended), or a `DateBlock` (upcoming).
/// Body: artist, venue · city, and an earned line. Trailing: a mini rating meter, or the D-count.
/// At accessibility text sizes the tear-off moves above the body and the row grows to fit.
public struct StubRow: View {
    public enum Style: Equatable, Sendable {
        case attended(number: Int?)
        case upcoming
    }

    let title: String
    let place: String?
    let day: ShowDay
    let style: Style
    let rating: Int?
    let earned: String?
    let seed: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public static let tearWidth: CGFloat = 92

    public init(title: String, place: String?, day: ShowDay, style: Style, rating: Int? = nil, earned: String? = nil, seed: String? = nil) {
        self.title = title
        self.place = place
        self.day = day
        self.style = style
        self.rating = rating
        self.earned = earned
        self.seed = seed ?? title
    }

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    tearOff
                    bodyText
                    trailing
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.stage, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.hairline))
            } else {
                HStack(spacing: 0) {
                    tearOff
                        .frame(width: Self.tearWidth)
                    bodyText
                        .padding(.leading, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                        .padding(.trailing, 16)
                }
                .padding(.vertical, 12)
                .frame(minHeight: 88)
                .background { stubBackground }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StubSpeech.label(number: number, title: title, place: place, dateText: day.longText,
                                             rating: rating, earned: earned, upcoming: style == .upcoming))
    }

    private var number: Int? {
        if case let .attended(n) = style { return n }
        return nil
    }

    private var stubBackground: some View {
        let shape = StubShape(tearWidth: Self.tearWidth)
        return ZStack(alignment: .leading) {
            shape.fill(Ink.stage)
            Rectangle().fill(Poster(seed: seed).a).frame(width: 4)
            StubPerforation(tearWidth: Self.tearWidth).stroke(Ink.perforation, style: StubPerforation.style)
        }
        .clipShape(shape)
        .overlay(shape.stroke(Ink.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private var tearOff: some View {
        switch style {
        case let .attended(number?):
            VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .center, spacing: 1) {
                Text("No.").type(.kickerS).foregroundStyle(Ink.dim)
                Text(StubNumber.format(number)).type(.numeralsM).foregroundStyle(Ink.paper)
                Text(Self.shortDate(day)).type(.kickerS).foregroundStyle(Ink.ember)
            }
        case .attended(.none), .upcoming:
            DateBlock(day: day, showYear: style != .upcoming)
        }
    }

    private var bodyText: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .type(.headlineM)
                .foregroundStyle(Ink.paper)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            if let place, !place.isEmpty {
                Text(place)
                    .font(.subheadline)
                    .foregroundStyle(Ink.dim)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }
            if let earned {
                Text(earned).type(.kickerS).foregroundStyle(Ink.dim)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch style {
        case .attended:
            if let rating {
                HStack(alignment: .center, spacing: 6) {
                    MiniRatingMeter(rating: rating)
                    Text(RatingScale.display(rating)).type(.numeralsS).foregroundStyle(Ink.paper)
                }
            }
        case .upcoming:
            let days = ShowDay.today().days(until: day)
            Text(days <= 0 ? "TODAY" : "\(days)D")
                .type(.numeralsS)
                .foregroundStyle(days <= 7 ? Ink.ember : Ink.dim)
        }
    }

    /// "14 MAR": day then month, whatever the locale's order, like a printed stub.
    static func shortDate(_ day: ShowDay) -> String {
        let date = day.date(hour: 12)
        return date.formatted(.dateTime.day()) + " " + date.formatted(.dateTime.month(.abbreviated)).uppercased()
    }
}

/// Five 3×14pt bars, read-only. Stored 1–10, half steps.
public struct MiniRatingMeter: View {
    let rating: Int?

    public init(rating: Int?) {
        self.rating = rating
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(RatingScale.bars(rating).enumerated()), id: \.offset) { _, bar in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1).fill(Ink.hairline)
                    if bar != .empty {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Ink.ember)
                            .frame(height: bar == .full ? 14 : 7)
                    }
                }
                .frame(width: 3, height: 14)
            }
        }
        .accessibilityHidden(true)
    }
}

/// VoiceOver sentence for a stub: one element per stub (DESIGN §5.7).
public enum StubSpeech {
    public static func label(number: Int?, title: String, place: String?, dateText: String, rating: Int?,
                             earned: String?, upcoming: Bool) -> String {
        var sentences: [String] = []
        if let number { sentences.append("Show \(number)") }
        if let place, !place.isEmpty {
            sentences.append("\(title) at \(place)")
        } else {
            sentences.append(title)
        }
        sentences.append(upcoming ? "Coming up \(dateText)" : dateText)
        if let rating { sentences.append("Rated \(RatingScale.spoken(rating))") }
        if let earned, !earned.isEmpty { sentences.append(earned.capitalized) }
        return sentences.joined(separator: ". ") + "."
    }
}
