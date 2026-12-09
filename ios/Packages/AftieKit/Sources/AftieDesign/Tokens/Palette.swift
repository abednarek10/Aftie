import SwiftUI

/// Raw sRGB values behind the colour tokens. Kept as plain numbers so contrast can be
/// unit-tested (see `Contrast`) without resolving SwiftUI colours.
public enum InkSpec {
    public struct RGB: Equatable, Sendable {
        public let r: Double
        public let g: Double
        public let b: Double

        public init(_ r: Double, _ g: Double, _ b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        public init(hex: UInt32) {
            self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
        }

        /// `self` drawn at `alpha` over an opaque `background` (sRGB compositing, as SwiftUI does).
        public func over(_ background: RGB, alpha: Double) -> RGB {
            RGB(r * alpha + background.r * (1 - alpha),
                g * alpha + background.g * (1 - alpha),
                b * alpha + background.b * (1 - alpha))
        }

        public var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    }

    public static let night = RGB(0.039, 0.039, 0.047)      // #0A0A0C
    public static let stage = RGB(0.078, 0.075, 0.086)      // raised surfaces
    public static let paper = RGB(0.953, 0.937, 0.902)      // #F3EFE6 warm off-white
    public static let ember = RGB(1.0, 0.353, 0.212)        // #FF5A36 the one accent
    public static let carbon = RGB(hex: 0x1A1814)           // text ink on paper stubs
    public static let emberInk = RGB(hex: 0xC2381A)         // ember for text on paper

    /// Opacities of `paper` over `night` (DESIGN §5.2).
    public static let dimAlpha = 0.56
    /// 40%, up from 32%: 32% on night is ~2.6:1 and fails WCAG even for large text.
    public static let faintAlpha = 0.40
    public static let hairlineAlpha = 0.12
    public static let perforationAlpha = 0.20
}

/// Aftie's visual language. Dark-only, ink-and-stage-light.
/// Shared by app + widget so the widget is unmistakably the same object.
///
/// Contrast on `night`: paper ~17:1, ember ~6.4:1 (text at any size), dim ~5.8:1 (body-size
/// secondary text), faint ~3.4:1 (large text and non-text UI only), hairline is decorative.
public enum Ink {
    public static let night = InkSpec.night.color
    public static let stage = InkSpec.stage.color
    public static let paper = InkSpec.paper.color
    public static let ember = InkSpec.ember.color
    public static let dim = paper.opacity(InkSpec.dimAlpha)
    public static let faint = paper.opacity(InkSpec.faintAlpha)
    public static let hairline = paper.opacity(InkSpec.hairlineAlpha)

    // Paper objects (ticket stubs, share cards): the one light thing, carrying light where it means something.
    /// Text ink on paper (~15:1).
    public static let carbon = InkSpec.carbon.color
    /// Ember for text on paper (~4.7:1; plain ember on paper is ~2.7:1). Stubs and share cards only.
    public static let emberInk = InkSpec.emberInk.color
    /// The dashed tear line on stubs.
    public static let perforation = paper.opacity(InkSpec.perforationAlpha)
}

/// WCAG 2.x relative luminance and contrast ratio.
public enum Contrast {
    public static func luminance(_ c: InkSpec.RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    public static func ratio(_ a: InkSpec.RGB, _ b: InkSpec.RGB) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// Fixed-size faces. Prefer `TypeToken` / `.type(_:)`, which scale with Dynamic Type;
/// `Typeface` stays for the widget and for sizes derived from layout (e.g. poster glyphs).
public enum Typeface {
    /// Compressed, black-weight display face: the masthead voice.
    public static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black).width(.compressed)
    }
    /// Condensed bold for names in lists.
    public static func headline(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold).width(.condensed)
    }
    /// Small, tracked-out caps for kickers ("UP NEXT", "FESTIVAL").
    public static func kicker(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .semibold).width(.expanded)
    }
    /// Editorial serif for prose and captions.
    public static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        let f = Font.system(size: size, weight: .regular, design: .serif)
        return italic ? f.italic() : f
    }
    /// Tabular numerals for countdowns.
    public static func numerals(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black).width(.compressed).monospacedDigit()
    }
}

/// Deterministic "poster" colors per artist/festival, so a show always wears the same
/// light everywhere (home, detail, widget) with zero images or network.
public struct Poster: Sendable {
    public let a: Color
    public let b: Color
    public let glow: Color

    public init(seed: String) {
        let h = Poster.hash(seed)
        let hue = Double(h % 360) / 360
        let shift = 0.08 + Double((h >> 9) % 18) / 100     // 0.08–0.25 hue rotation
        a = Color(hue: hue, saturation: 0.78, brightness: 0.62)
        b = Color(hue: (hue + shift).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.22)
        glow = Color(hue: (hue + 0.04).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 1.0)
    }

    /// FNV-1a over the lowercased seed. String.hashValue is randomized per process and would
    /// change colors every launch.
    public static func hash(_ seed: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in seed.lowercased().utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }

    /// A stage-light background: deep base, a hot spot top-leading, falling off to night.
    public var background: some View {
        ZStack {
            LinearGradient(colors: [a, b, Ink.night], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [glow.opacity(0.55), .clear], center: UnitPoint(x: 0.15, y: 0.05), startRadius: 0, endRadius: 320)
                .blendMode(.screen)
        }
    }
}
