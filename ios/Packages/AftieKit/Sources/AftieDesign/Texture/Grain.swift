import CoreGraphics
import Foundation
import SwiftUI

/// Film-grain overlay so gradients feel printed, not rendered. Deterministic, so no shimmer.
///
/// The noise is generated once into a small bitmap tile (`GrainTile`) and tiled, instead of
/// drawing thousands of rects on every body evaluation (ARCHITECTURE §2.1). Off in Low Power Mode.
public struct Grain: View {
    var opacity: Double

    public init(opacity: Double = 0.07) {
        self.opacity = opacity
    }

    public var body: some View {
        if MotionPolicy.current(reduceMotion: false).showsGrain, let tile = GrainTile.shared {
            Image(decorative: tile, scale: 1)
                .resizable(resizingMode: .tile)
                .opacity(opacity)
                .blendMode(.overlay)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A 256×256 premultiplied-RGBA noise tile: about one pixel in 90 is white at a random alpha,
/// the same density the original per-frame `Canvas` grain drew. Built lazily on first use.
enum GrainTile {
    static let side = 256
    static let seed: UInt64 = 0xA57
    /// One in `density` pixels is a speck.
    static let density: UInt64 = 90

    static let shared: CGImage? = make(side: side, seed: seed)

    static func pixels(side: Int, seed: UInt64) -> [UInt8] {
        var rng = SplitMix(seed: seed)
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            guard rng.next() % density == 0 else { continue }
            let alpha = UInt8(Double(rng.next() % 100) / 100 * 255)
            bytes[i * 4] = alpha       // premultiplied white: r = g = b = a
            bytes[i * 4 + 1] = alpha
            bytes[i * 4 + 2] = alpha
            bytes[i * 4 + 3] = alpha
        }
        return bytes
    }

    static func make(side: Int, seed: UInt64) -> CGImage? {
        let data = Data(pixels(side: side, seed: seed)) as CFData
        guard let provider = CGDataProvider(data: data),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

/// SplitMix64: tiny, fast, deterministic PRNG.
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
