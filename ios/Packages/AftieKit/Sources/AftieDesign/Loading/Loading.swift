import SwiftUI

/// The only loading indicator: a 2pt hairline that an ember segment sweeps along (*Fader*).
/// Replaces every `ProgressView` (DESIGN §5.10). No spinners on primary paths.
///
///     FaderLine(isActive: isSearching)            // indeterminate
///     FaderLine(progress: 0.4)                    // determinate, fills left to right
public struct FaderLine: View {
    var isActive: Bool
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isActive: Bool = true, progress: Double? = nil) {
        self.isActive = isActive
        self.progress = progress
    }

    public var body: some View {
        let policy = MotionPolicy.current(reduceMotion: reduceMotion)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Ink.hairline)
                if isActive {
                    if let progress {
                        Rectangle()
                            .fill(Ink.ember)
                            .frame(width: geo.size.width * FaderMath.clamp(progress))
                            .animation(.easeOut(duration: Motion.quick), value: progress)
                    } else if policy.animatesAmbient {
                        TimelineView(.animation) { ctx in
                            let segment = FaderMath.sweep(at: ctx.date.timeIntervalSinceReferenceDate)
                            Rectangle()
                                .fill(Ink.ember)
                                .frame(width: geo.size.width * segment.width)
                                .offset(x: geo.size.width * segment.start)
                        }
                    } else {
                        Rectangle().fill(Ink.ember.opacity(0.6))
                    }
                }
            }
            .clipped()
        }
        .frame(height: 2)
        .accessibilityElement()
        .accessibilityLabel("Loading")
        .accessibilityHidden(!isActive)
        .accessibilityIdentifier("fader.line")
    }
}

/// Pure maths behind `FaderLine`, in fractions of the line's width.
public enum FaderMath {
    public static let segmentWidth: Double = 0.3

    public static func clamp(_ progress: Double) -> Double { min(max(progress, 0), 1) }

    /// Ease-in-out (quadratic) over 0...1.
    public static func easeInOut(_ p: Double) -> Double {
        p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
    }

    /// Where the indeterminate segment is at time `t`: it enters fully off the leading edge and
    /// leaves fully past the trailing edge once every `Motion.faderPeriod` seconds.
    public static func sweep(at t: Double, period: Double = Motion.faderPeriod) -> (start: Double, width: Double) {
        let phase = (t.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period) / period
        let travel = 1 + segmentWidth
        return (start: -segmentWidth + easeInOut(phase) * travel, width: segmentWidth)
    }
}

/// Static placeholder lines where content is on its way (no shimmer, no spinner).
/// Read by VoiceOver as one element with `label`.
public struct SkeletonLines: View {
    let widths: [CGFloat]
    var lineHeight: CGFloat
    var spacing: CGFloat
    let label: String

    public init(widths: [CGFloat], lineHeight: CGFloat = 18, spacing: CGFloat = 12, label: String) {
        self.widths = widths
        self.lineHeight = lineHeight
        self.spacing = spacing
        self.label = label
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Ink.stage)
                    .frame(maxWidth: width, minHeight: lineHeight, maxHeight: lineHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("skeleton")
    }
}

/// A placeholder card the size of the content it stands in for.
public struct SkeletonBlock: View {
    var height: CGFloat
    var cornerRadius: CGFloat

    public init(height: CGFloat, cornerRadius: CGFloat = 24) {
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Ink.stage)
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Ink.hairline))
            .frame(height: height)
            .accessibilityHidden(true)
    }
}
