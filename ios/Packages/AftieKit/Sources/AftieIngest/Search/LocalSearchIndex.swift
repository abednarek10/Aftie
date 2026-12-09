import AftieCore
import Foundation

/// One show the device knows about: one of the user's own shows, or a catalog show that came back
/// from a remote search recently (ARCHITECTURE §2.3). Value type, built off the main actor.
public struct SearchDoc: Sendable, Equatable, Identifiable {
    public let eventID: UUID
    /// The user's entry for this show, when it's theirs.
    public let entryID: UUID?
    /// Headliner, or the festival name.
    public let title: String
    public let venue: String?
    public let city: String?
    public let day: ShowDay
    public let endDay: ShowDay?
    public let isFestival: Bool
    public let songCount: Int

    let titleTokens: [String]
    let otherTokens: [String]
    let placeTokens: [String]
    let lastDayNumber: Int

    public var id: UUID { eventID }
    public var isMine: Bool { entryID != nil }

    public init(eventID: UUID, entryID: UUID?, title: String, eventName: String? = nil, lineup: [String] = [],
                venue: String?, city: String?, day: ShowDay, endDay: ShowDay? = nil, isFestival: Bool = false, songCount: Int = 0) {
        self.eventID = eventID
        self.entryID = entryID
        self.title = title
        self.venue = venue
        self.city = city
        self.day = day
        self.endDay = endDay
        self.isFestival = isFestival
        self.songCount = songCount
        titleTokens = NameNormalizer.tokens(title)
        var other: [String] = []
        if let eventName, eventName != title { other += NameNormalizer.tokens(eventName) }
        for act in lineup where act != title { other += NameNormalizer.tokens(act) }
        otherTokens = other
        placeTokens = NameNormalizer.tokens(venue) + NameNormalizer.tokens(city)
        lastDayNumber = (endDay ?? day).dayNumber
    }

    public static func == (a: SearchDoc, b: SearchDoc) -> Bool {
        a.eventID == b.eventID && a.entryID == b.entryID && a.title == b.title && a.venue == b.venue && a.city == b.city
            && a.day == b.day && a.endDay == b.endDay && a.songCount == b.songCount
    }
}

public struct SearchHit: Sendable, Equatable {
    public let doc: SearchDoc
    public let score: Double
}

/// The on-device index: answers every keystroke synchronously, in well under the 50ms budget for
/// a 5,000-show corpus (a linear scan over pre-tokenised docs; no network, no spinner).
///
/// Score = name match × ownership boost × recency. Every typed token must be the prefix of a word
/// in the show's title, lineup, venue or city; a typed year must match the show's year.
public struct LocalSearchIndex: Sendable {
    public private(set) var docs: [SearchDoc]

    /// Your own shows outrank catalog shows with the same match ("an artist you've seen beats one you haven't").
    public static let ownershipBoost = 1.6

    public init(_ docs: [SearchDoc] = []) {
        self.docs = docs
    }

    public var count: Int { docs.count }

    public mutating func upsert(_ doc: SearchDoc) {
        if let i = docs.firstIndex(where: { $0.eventID == doc.eventID }) {
            // A catalog doc never downgrades an owned one.
            if docs[i].isMine && !doc.isMine { return }
            docs[i] = doc
        } else {
            docs.append(doc)
        }
    }

    public func query(_ q: SearchQuery, today: ShowDay = .today(), limit: Int = 30) -> [SearchHit] {
        guard !q.tokens.isEmpty else { return [] }
        let todayNumber = today.dayNumber
        var hits: [SearchHit] = []
        for doc in docs {
            if let year = q.year, doc.day.year != year, (doc.endDay?.year ?? doc.day.year) != year { continue }
            guard let match = Self.match(q.tokens, doc) else { continue }
            let score = match * (doc.isMine ? Self.ownershipBoost : 1) * Self.recency(doc, todayNumber: todayNumber)
            hits.append(SearchHit(doc: doc, score: score))
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.doc.day > b.doc.day
        }
        return Array(hits.prefix(limit))
    }

    /// Mean per-token score, or nil if any token matches nothing.
    static func match(_ tokens: [String], _ doc: SearchDoc) -> Double? {
        var total = 0.0
        for token in tokens {
            let s = max(field(token, doc.titleTokens, exact: 1.0, prefix: 0.8),
                        field(token, doc.otherTokens, exact: 0.7, prefix: 0.55),
                        field(token, doc.placeTokens, exact: 0.6, prefix: 0.45))
            if s == 0 { return nil }
            total += s
        }
        // A query that starts the title ("fonta" -> "Fontaines D.C.") beats one that lands mid-name.
        let leads = doc.titleTokens.first.map { $0.hasPrefix(tokens[0]) } ?? false
        return total / Double(tokens.count) + (leads ? 0.1 : 0)
    }

    static func field(_ token: String, _ words: [String], exact: Double, prefix: Double) -> Double {
        var best = 0.0
        for w in words {
            if w == token { return exact }
            if w.hasPrefix(token) { best = prefix }
        }
        return best
    }

    /// Soon beats far (upcoming); recent beats old (past). Gentle: it orders ties, never buries a match.
    static func recency(_ doc: SearchDoc, todayNumber: Int) -> Double {
        let days = abs(doc.lastDayNumber - todayNumber)
        return 1 / (1 + Double(days) / 3650)
    }
}
