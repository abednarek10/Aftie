import Foundation

/// Ratings are stored 1–10 and shown as a five-bar meter in half steps (D9): stored 9 = 4.5 bars.
public enum RatingScale {
    public static let stored: ClosedRange<Int> = 1...10
    public static let barCount = 5

    public enum Bar: Equatable, Sendable { case empty, half, full }

    /// The five bars for a stored rating; nil (unrated) is all empty.
    public static func bars(_ rating: Int?) -> [Bar] {
        let r = min(max(rating ?? 0, 0), stored.upperBound)
        return (0..<barCount).map { k in
            let left = r - k * 2
            if left >= 2 { return .full }
            return left == 1 ? .half : .empty
        }
    }

    /// "4.5", "4", "0.5".
    public static func display(_ rating: Int) -> String {
        let r = min(max(rating, 0), stored.upperBound)
        return r % 2 == 0 ? "\(r / 2)" : "\(r / 2).5"
    }

    /// For VoiceOver: "4 and a half out of 5", "4 out of 5", "Half out of 5".
    public static func spoken(_ rating: Int) -> String {
        let r = min(max(rating, 0), stored.upperBound)
        let whole = r / 2
        if r % 2 == 0 { return "\(whole) out of 5" }
        return whole == 0 ? "Half out of 5" : "\(whole) and a half out of 5"
    }
}

/// Ticket-stub numbering: "No. 048".
public enum StubNumber {
    public static func format(_ n: Int) -> String {
        String(format: "%03d", max(n, 0))
    }
}

/// Countdown phrasing for VoiceOver, rounded to the minute so it doesn't chatter every second.
public enum CountdownSpeech {
    public static func label(_ c: Countdown) -> String {
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let parts: [String]
        if c.days > 0 {
            parts = [unit(c.days, "day"), unit(c.hours, "hour")]
        } else if c.hours > 0 {
            parts = [unit(c.hours, "hour"), unit(c.minutes, "minute")]
        } else {
            parts = [unit(c.minutes, "minute")]
        }
        return parts.joined(separator: ", ") + " until the show"
    }
}
