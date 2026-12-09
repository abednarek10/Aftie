import SwiftUI

/// The Dynamic Type-native type scale (DESIGN §5.1). Every token grows with the user's text size,
/// relative to a system text style, up to a per-token cap so display faces don't explode.
///
///     Text("AFTIE").type(.displayL)
public enum TypeToken: String, CaseIterable, Sendable {
    case displayXXL, displayXL, displayL, displayM, displayS
    case headlineL, headlineM, headlineS
    case serifL, serifM, serifS
    case kicker, kickerS
    case numeralsXL, numeralsL, numeralsM, numeralsS

    public enum Face: Sendable, Equatable {
        /// System black, compressed.
        case display
        /// System bold, condensed.
        case headline
        /// New York (system serif), italic.
        case serif
        /// System semibold, expanded, tracked 0.2em, uppercase.
        case kicker
        /// System black, compressed, tabular digits.
        case numerals
    }

    /// Relative-to text style, mirrored as a plain enum so the table is testable and Sendable.
    public enum Style: Sendable, Equatable {
        case largeTitle, title, title2, title3, headline, body, callout, subheadline, caption, caption2

        public var textStyle: Font.TextStyle {
            switch self {
            case .largeTitle: .largeTitle
            case .title: .title
            case .title2: .title2
            case .title3: .title3
            case .headline: .headline
            case .body: .body
            case .callout: .callout
            case .subheadline: .subheadline
            case .caption: .caption
            case .caption2: .caption2
            }
        }
    }

    public struct Spec: Sendable, Equatable {
        public let size: CGFloat
        public let face: Face
        public let relativeTo: Style
        /// The most this token may grow, as a multiple of `size`.
        public let maxScale: CGFloat
    }

    public var spec: Spec {
        switch self {
        case .displayXXL: Spec(size: 150, face: .display, relativeTo: .largeTitle, maxScale: 1.0)
        case .displayXL: Spec(size: 84, face: .display, relativeTo: .largeTitle, maxScale: 1.3)
        case .displayL: Spec(size: 64, face: .display, relativeTo: .largeTitle, maxScale: 1.4)
        case .displayM: Spec(size: 40, face: .display, relativeTo: .title, maxScale: 1.6)
        case .displayS: Spec(size: 30, face: .display, relativeTo: .title2, maxScale: 1.8)
        case .headlineL: Spec(size: 28, face: .headline, relativeTo: .title2, maxScale: 2.0)
        case .headlineM: Spec(size: 22, face: .headline, relativeTo: .title3, maxScale: 2.2)
        case .headlineS: Spec(size: 17, face: .headline, relativeTo: .headline, maxScale: 2.5)
        case .serifL: Spec(size: 22, face: .serif, relativeTo: .title3, maxScale: 2.2)
        case .serifM: Spec(size: 19, face: .serif, relativeTo: .body, maxScale: 2.5)
        case .serifS: Spec(size: 15, face: .serif, relativeTo: .callout, maxScale: 2.5)
        case .kicker: Spec(size: 11, face: .kicker, relativeTo: .caption, maxScale: 2.0)
        case .kickerS: Spec(size: 9, face: .kicker, relativeTo: .caption2, maxScale: 2.0)
        case .numeralsXL: Spec(size: 72, face: .numerals, relativeTo: .largeTitle, maxScale: 1.3)
        case .numeralsL: Spec(size: 54, face: .numerals, relativeTo: .largeTitle, maxScale: 1.4)
        case .numeralsM: Spec(size: 30, face: .numerals, relativeTo: .title, maxScale: 1.8)
        case .numeralsS: Spec(size: 15, face: .numerals, relativeTo: .subheadline, maxScale: 2.5)
        }
    }

    /// Clamp a Dynamic Type-scaled size to this token's cap. Never shrinks below the system's own
    /// scaling (small text settings still get smaller text).
    public func clamped(_ scaledSize: CGFloat) -> CGFloat {
        min(scaledSize, spec.size * spec.maxScale)
    }

    /// Letter spacing for `size`: kickers track out 0.2em, everything else is set solid.
    public func tracking(at size: CGFloat) -> CGFloat {
        spec.face == .kicker ? size * 0.2 : 0
    }

    public var isUppercased: Bool { spec.face == .kicker }

    /// The font at an explicit point size (already scaled).
    public func font(size: CGFloat) -> Font {
        switch spec.face {
        case .display: Typeface.display(size)
        case .headline: Typeface.headline(size)
        case .serif: Typeface.serif(size, italic: true)
        case .kicker: Typeface.kicker(size)
        case .numerals: Typeface.numerals(size)
        }
    }
}

/// Applies a `TypeToken`, scaling it with Dynamic Type via `@ScaledMetric`.
struct TypeTokenModifier: ViewModifier {
    let token: TypeToken
    @ScaledMetric private var scaled: CGFloat

    init(token: TypeToken) {
        self.token = token
        _scaled = ScaledMetric(wrappedValue: token.spec.size, relativeTo: token.spec.relativeTo.textStyle)
    }

    func body(content: Content) -> some View {
        let size = token.clamped(scaled)
        content
            .font(token.font(size: size))
            .tracking(token.tracking(at: size))
            .textCase(token.isUppercased ? .uppercase : nil)
    }
}

public extension View {
    /// Set text in a Dynamic Type-scaled token from the type scale.
    func type(_ token: TypeToken) -> some View {
        modifier(TypeTokenModifier(token: token))
    }
}
