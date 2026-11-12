import SwiftUI

/// Aftie's visual language. Dark-first, ink-and-stage-light.
/// Shared by app + widget so the widget is unmistakably the same object.
public enum Ink {
    public static let night = Color(red: 0.039, green: 0.039, blue: 0.047)     // #0A0A0C
    public static let stage = Color(red: 0.078, green: 0.075, blue: 0.086)     // raised surfaces
    public static let paper = Color(red: 0.953, green: 0.937, blue: 0.902)     // #F3EFE6 warm off-white
    public static let ember = Color(red: 1.0, green: 0.353, blue: 0.212)       // #FF5A36 the one accent
    public static let dim = paper.opacity(0.56)
    public static let faint = paper.opacity(0.32)
    public static let hairline = paper.opacity(0.12)
}

public enum Typeface {
    /// Compressed, black-weight display face — the masthead voice.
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
        // FNV-1a — String.hashValue is randomized per process and would change colors every launch.
        var h: UInt64 = 0xcbf29ce484222325
        for byte in seed.lowercased().utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        let hue = Double(h % 360) / 360
        let shift = 0.08 + Double((h >> 9) % 18) / 100     // 0.08–0.25 hue rotation
        a = Color(hue: hue, saturation: 0.78, brightness: 0.62)
        b = Color(hue: (hue + shift).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.22)
        glow = Color(hue: (hue + 0.04).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 1.0)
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
