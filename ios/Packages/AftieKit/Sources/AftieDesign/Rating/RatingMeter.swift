import AftieCore
import SwiftUI

/// Five bars, stored 1–10 in half steps (DESIGN §5.10, D9). No stars, no grid.
///
/// - Tap bar k to set k of 5; tap the bar holding the rating again to clear it.
/// - `.full` also takes a horizontal drag for halves.
/// - VoiceOver: one adjustable element ("4 and a half out of 5"), stepping by half a bar.
///
/// `onCommit` fires once per finished gesture with the new value (the 1-tap save on Home and Show).
public struct RatingMeter: View {
    public enum Size: Sendable {
        /// Recap sheet and the Show's recap panel: 72pt bars, drag for halves.
        case full
        /// Still ringing cards: 44pt bars, taps only (the card scrolls sideways).
        case compact

        var height: CGFloat { self == .full ? 72 : 44 }
        var spacing: CGFloat { self == .full ? 8 : 6 }
        var allowsDrag: Bool { self == .full }
    }

    @Binding var rating: Int?
    let size: Size
    let onCommit: ((Int?) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(rating: Binding<Int?>, size: Size = .full, onCommit: ((Int?) -> Void)? = nil) {
        _rating = rating
        self.size = size
        self.onCommit = onCommit
    }

    public var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: size.spacing) {
                ForEach(Array(RatingScale.bars(rating).enumerated()), id: \.offset) { index, bar in
                    barView(bar, index: index)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let fraction = geo.size.width > 0 ? Double(location.x / geo.size.width) : 0
                set(RatingMeterMath.tap(bar: RatingMeterMath.bar(atFraction: fraction), current: rating))
                onCommit?(rating)
            }
            .gesture(drag(width: geo.size.width), including: size.allowsDrag ? .all : .subviews)
        }
        .frame(height: size.height)
        .frame(minWidth: 5 * 44 + 4 * size.spacing)
        .haptic(.selection, trigger: rating)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(rating.map(RatingScale.spoken) ?? "Not rated")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(RatingMeterMath.increment(rating))
            case .decrement: set(RatingMeterMath.decrement(rating))
            @unknown default: break
            }
            onCommit?(rating)
        }
        .accessibilityAction {
            if rating == nil {
                set(RatingMeterMath.accessibilityDefault)
                onCommit?(rating)
            }
        }
        .accessibilityIdentifier("rating.meter")
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let fraction = width > 0 ? Double(value.location.x / width) : 0
                set(RatingMeterMath.value(atFraction: fraction))
            }
            .onEnded { _ in
                onCommit?(rating)
            }
    }

    private func set(_ value: Int?) {
        guard value != rating else { return }
        if reduceMotion {
            rating = value
        } else {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { rating = value }
        }
    }

    private func barView(_ bar: RatingScale.Bar, index: Int) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Ink.stage)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Ink.hairline))
                if bar != .empty {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Ink.ember)
                        .frame(height: bar == .full ? geo.size.height : geo.size.height / 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
