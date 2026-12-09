import Foundation

/// The five-bar `RatingMeter` (DESIGN §5.10): stored 1–10, shown in half bars.
///
/// - Tap bar k (1...5) sets 2k. Tapping the bar that already holds the rating clears it.
/// - Dragging across the meter picks half bars: the fraction of the width maps onto 1...10.
/// - VoiceOver adjusts by half a bar; activating an empty meter sets 3 of 5.
public enum RatingMeterMath {
    /// What a tap on bar `bar` (1-based) does to `current`.
    public static func tap(bar: Int, current: Int?) -> Int? {
        let k = min(max(bar, 1), RatingScale.barCount)
        return current == 2 * k ? nil : 2 * k
    }

    /// The bar (1-based) under a point `fraction` (0...1) of the way across the meter.
    public static func bar(atFraction fraction: Double) -> Int {
        let f = min(max(fraction, 0), 0.999_999)
        return Int(f * Double(RatingScale.barCount)) + 1
    }

    /// The stored value a drag at `fraction` (0...1) selects: half-bar resolution, never 0.
    public static func value(atFraction fraction: Double) -> Int {
        let f = min(max(fraction, 0), 1)
        let halves = Int((f * Double(RatingScale.stored.upperBound)).rounded(.up))
        return min(max(halves, RatingScale.stored.lowerBound), RatingScale.stored.upperBound)
    }

    public static func increment(_ current: Int?) -> Int {
        min((current ?? 0) + 1, RatingScale.stored.upperBound)
    }

    /// Stepping below half a bar clears the rating.
    public static func decrement(_ current: Int?) -> Int? {
        guard let current, current > RatingScale.stored.lowerBound else { return nil }
        return current - 1
    }

    /// Activating an empty meter with VoiceOver: 3 of 5.
    public static let accessibilityDefault = 6

    /// "4 of 5", "4 and a half of 5" (copy C8), for the label under the meter.
    public static func label(_ rating: Int?) -> String? {
        guard let rating else { return nil }
        let r = min(max(rating, 1), RatingScale.stored.upperBound)
        let whole = r / 2
        if r % 2 == 0 { return "\(whole) of 5" }
        return whole == 0 ? "Half of 5" : "\(whole) and a half of 5"
    }
}
