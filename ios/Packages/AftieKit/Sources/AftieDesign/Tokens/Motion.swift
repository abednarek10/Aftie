import Foundation
import SwiftUI

/// The motion vocabulary (DESIGN §5.8). Engineers use these names, never raw spring numbers.
public enum Motion {
    // MARK: Timing tokens (seconds)
    public static let instant: Double = 0.1
    public static let quick: Double = 0.2
    public static let base: Double = 0.35
    public static let slow: Double = 0.6
    public static let ceremony: Double = 1.2

    // MARK: Named motions
    /// Every tappable: scale 0.96 (0.98 for rows).
    public static let press = Animation.spring(response: 0.25, dampingFraction: 0.6)
    /// Every count: pair with `.contentTransition(.numericText(...))`.
    public static let roll = Animation.snappy
    /// Covers fade in.
    public static let curtain = Animation.easeInOut(duration: slow)
    /// Reveal cards and suggestions arriving; stagger each by `dealStagger`.
    public static let deal = Animation.spring(response: 0.5, dampingFraction: 0.8)
    public static let dealStagger: Double = 0.04
    /// Add confirmed, milestone: the ember flood.
    public static let stamp = Animation.spring(response: 0.35, dampingFraction: 0.75)
    /// How long the *Stamp* holds before the sheet dismisses.
    public static let stampHold: Double = 0.85
    /// Recap kept: the stub's tear-off separates and settles.
    public static let tear = Animation.spring(response: 0.35, dampingFraction: 0.6)
    /// Countdown reaches doors.
    public static let houseLights = Animation.spring(response: 0.6, dampingFraction: 0.7)
    /// Year Live cards.
    public static let page = Animation.easeOut(duration: base)
    /// Remove, filtering, dismissed suggestions.
    public static let collapse = Animation.smooth(duration: 0.35)
    /// Sections settling after data changes (new show slides into place).
    public static let settle = Animation.spring(response: 0.5, dampingFraction: 0.85)
    /// `FaderLine` indeterminate sweep period.
    public static let faderPeriod: Double = 1.4

    /// Under Reduce Motion every transition becomes a `quick` cross-fade.
    public static func resolved(_ animation: Animation, policy: MotionPolicy) -> Animation {
        policy.animatesTransitions ? animation : .easeInOut(duration: quick)
    }

    // MARK: Transitions
    /// *Stamp* overlay insertion.
    public static let stampTransition = AnyTransition.opacity.combined(with: .scale(scale: 1.08))
    /// *Deal* insertion.
    public static let dealTransition = AnyTransition.scale(scale: 0.92).combined(with: .opacity).combined(with: .offset(y: 24))
    /// *Curtain* for covers.
    public static let curtainTransition = AnyTransition.opacity.combined(with: .scale(scale: 0.98))
}

/// What motion is allowed right now. Reduce Motion and Low Power Mode both turn the ambient
/// loops (stage lights, equalizer, pulsing dot) off and every transition into a cross-fade;
/// Low Power Mode also turns grain off.
public struct MotionPolicy: Equatable, Sendable {
    public let reduceMotion: Bool
    public let lowPower: Bool

    public init(reduceMotion: Bool, lowPower: Bool) {
        self.reduceMotion = reduceMotion
        self.lowPower = lowPower
    }

    public var animatesTransitions: Bool { !reduceMotion && !lowPower }
    public var animatesAmbient: Bool { !reduceMotion && !lowPower }
    public var rollsNumbers: Bool { !reduceMotion }
    public var showsGrain: Bool { !lowPower }

    public static func current(reduceMotion: Bool, processInfo: ProcessInfo = .processInfo) -> MotionPolicy {
        MotionPolicy(reduceMotion: reduceMotion, lowPower: processInfo.isLowPowerModeEnabled)
    }
}

struct MotionAnimationModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.resolved(animation, policy: .current(reduceMotion: reduceMotion)), value: value)
    }
}

public extension View {
    /// `.animation(_:value:)` that respects Reduce Motion and Low Power Mode.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionAnimationModifier(animation: animation, value: value))
    }
}
