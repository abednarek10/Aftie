import AftieCore
import Foundation

/// A typed query, split into name tokens and an optional year ("phish 97", "Radiohead 2017").
/// The date decides the status, so there is no mode here: one field finds upcoming and past shows.
public struct SearchQuery: Equatable, Sendable {
    public let raw: String
    /// Normalised name tokens (the year removed).
    public let tokens: [String]
    public let year: Int?

    public init(_ raw: String, today: ShowDay = .today()) {
        self.raw = raw
        var tokens = NameNormalizer.tokens(raw)
        var year: Int?
        // The year is the last token that looks like one, and only when something else is typed too
        // ("1975" on its own is a band).
        if tokens.count > 1, let last = tokens.last, let y = Self.year(from: last, today: today) {
            year = y
            tokens.removeLast()
        }
        self.tokens = tokens
        self.year = year
    }

    /// Normalised text without the year: the cache key for remote results.
    public var text: String { tokens.joined(separator: " ") }

    /// Two or more characters of name: below that only local results are shown (DESIGN §4.4).
    public var isSearchable: Bool { text.count >= 2 }

    /// "1997" -> 1997; "97" -> 1997; "05" -> 2005 (two digits pivot on next year).
    static func year(from token: String, today: ShowDay) -> Int? {
        guard token.allSatisfy(\.isASCII), token.allSatisfy(\.isNumber), let n = Int(token) else { return nil }
        if token.count == 4, (1950...(today.year + 3)).contains(n) { return n }
        if token.count == 2 {
            let pivot = (today.year + 1) % 100
            return n <= pivot ? 2000 + n : 1900 + n
        }
        return nil
    }
}
