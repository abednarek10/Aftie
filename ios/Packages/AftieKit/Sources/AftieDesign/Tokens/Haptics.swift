import Foundation
import SwiftUI
#if os(iOS)
import CoreHaptics
#endif

/// The haptic vocabulary (DESIGN §5.9). Every tap gets visual (*Press*) and haptic feedback
/// in under 100ms; which haptic is decided here, by name.
public enum Haptic: String, CaseIterable, Sendable {
    /// Primary ember buttons.
    case primary
    /// Ghost and text buttons, Paste, pull-to-add threshold.
    case secondary
    /// Meter half-steps, toggles, pills, rail ticks.
    case selection
    /// Show added, recap kept, Keep all done, export ready.
    case success
    /// Show removed (with undo).
    case warning
    /// Only a real failure the user must act on.
    case error
    /// Each Reveal card arrival (throttled).
    case arrival
    /// Each Year Live advance.
    case advance
    /// *Tear*: the stub separating when a recap is kept.
    case tear

    #if os(iOS)
    public var feedback: SensoryFeedback {
        switch self {
        case .primary: .impact(weight: .medium)
        case .secondary: .impact(weight: .light)
        case .selection: .selection
        case .success: .success
        case .warning: .warning
        case .error: .error
        case .arrival: .impact(flexibility: .soft, intensity: 0.4)
        case .advance: .impact(flexibility: .soft, intensity: 0.5)
        case .tear: .impact(flexibility: .rigid, intensity: 0.8)
        }
    }
    #endif
}

public extension View {
    /// Play `haptic` whenever `trigger` changes. A no-op where the platform has no haptics.
    @ViewBuilder
    func haptic<T: Equatable>(_ haptic: Haptic, trigger: T) -> some View {
        #if os(iOS)
        sensoryFeedback(haptic.feedback, trigger: trigger)
        #else
        self
        #endif
    }
}

/// Core Haptics patterns that `.sensoryFeedback` can't express, as plain data so they're testable.
public struct HapticPattern: Equatable, Sendable {
    public struct Event: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case transient, continuous(duration: Double) }
        public let time: Double
        public let kind: Kind
        public let intensity: Float
        public let sharpness: Float
    }

    public struct Ramp: Equatable, Sendable {
        public let from: Float
        public let to: Float
        public let duration: Double
    }

    public let events: [Event]
    /// An intensity ramp over the continuous event, if any.
    public let ramp: Ramp?

    public var duration: Double {
        events.map { (e: Event) -> Double in
            if case let .continuous(d) = e.kind { return e.time + d }
            return e.time
        }.max() ?? 0
    }

    /// "The drop": three rising transients at 0/120/240ms, then a 300ms continuous swell.
    /// *House lights*, milestone stamps, the Year Live closing card.
    public static let drop = HapticPattern(events: [
        Event(time: 0, kind: .transient, intensity: 0.7, sharpness: 0.4),
        Event(time: 0.12, kind: .transient, intensity: 0.8, sharpness: 0.6),
        Event(time: 0.24, kind: .transient, intensity: 1.0, sharpness: 0.9),
        Event(time: 0.36, kind: .continuous(duration: 0.3), intensity: 0.7, sharpness: 0.5),
    ], ramp: nil)

    /// `HoldToConfirmButton`: continuous intensity 0.2 → 1.0 over 1.5s, then a sharp transient.
    public static let holdRamp = HapticPattern(events: [
        Event(time: 0, kind: .continuous(duration: 1.5), intensity: 1.0, sharpness: 0.3),
        Event(time: 1.5, kind: .transient, intensity: 1.0, sharpness: 1.0),
    ], ramp: Ramp(from: 0.2, to: 1.0, duration: 1.5))
}

#if os(iOS)
/// Plays `HapticPattern`s. Creates the engine lazily on first play, never at launch.
@MainActor
public final class HapticPlayer {
    public static let shared = HapticPlayer()
    private var engine: CHHapticEngine?

    private init() {}

    public func play(_ pattern: HapticPattern) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                let e = try CHHapticEngine()
                e.isAutoShutdownEnabled = true
                engine = e
            }
            guard let engine else { return }
            try engine.start()
            let player = try engine.makePlayer(with: try Self.chPattern(pattern))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptics are garnish; never surface an error.
        }
    }

    static func chPattern(_ pattern: HapticPattern) throws -> CHHapticPattern {
        let events = pattern.events.map { e -> CHHapticEvent in
            let params = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: e.intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: e.sharpness),
            ]
            switch e.kind {
            case .transient:
                return CHHapticEvent(eventType: .hapticTransient, parameters: params, relativeTime: e.time)
            case let .continuous(duration):
                return CHHapticEvent(eventType: .hapticContinuous, parameters: params, relativeTime: e.time, duration: duration)
            }
        }
        var curves: [CHHapticParameterCurve] = []
        if let ramp = pattern.ramp {
            curves.append(CHHapticParameterCurve(
                parameterID: .hapticIntensityControl,
                controlPoints: [
                    .init(relativeTime: 0, value: ramp.from),
                    .init(relativeTime: ramp.duration, value: ramp.to),
                ],
                relativeTime: 0
            ))
        }
        return try CHHapticPattern(events: events, parameterCurves: curves)
    }
}
#endif
