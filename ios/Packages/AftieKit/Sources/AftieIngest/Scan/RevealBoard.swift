import AftieCore
import Foundation

/// How far back a scan looks (DECISIONS D1): the last 12 months are free, forever; Aftie Plus reaches
/// back through the whole library. Upcoming calendar events are always included (a year ahead).
public struct ScanWindow: Sendable, Equatable {
    public var from: Date
    public var to: Date
    /// True when the free plan left older history out (the reveal says so, once, quietly).
    public var limitedByPlan: Bool

    public static let freeMonths = 12
    public static let plusYears = 25
    public static let aheadYears = 1

    public init(from: Date, to: Date, limitedByPlan: Bool) {
        self.from = from
        self.to = to
        self.limitedByPlan = limitedByPlan
    }

    public static func make(now: Date = .now, hasPlus: Bool, calendar: Calendar = .current) -> ScanWindow {
        let to = calendar.date(byAdding: .year, value: aheadYears, to: now) ?? now
        let from = hasPlus
            ? calendar.date(byAdding: .year, value: -plusYears, to: now) ?? now
            : calendar.date(byAdding: .month, value: -freeMonths, to: now) ?? now
        return ScanWindow(from: from, to: to, limitedByPlan: !hasPlus)
    }

    /// Photos can't be from the future.
    public func photoRange(now: Date = .now) -> (from: Date, to: Date) { (from, min(to, now)) }

    /// EventKit only searches a few years per predicate: one window per year.
    public func yearlyChunks(calendar: Calendar = .current) -> [(from: Date, to: Date)] {
        var out: [(Date, Date)] = []
        var start = from
        while start < to {
            let end = min(calendar.date(byAdding: .year, value: 1, to: start) ?? to, to)
            out.append((start, end))
            start = end
        }
        return out
    }
}

/// One card on the reveal.
public struct RevealCard<Event: Sendable>: Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var venue: String?
    public var city: String?
    public var day: ShowDay
    public var endDay: ShowDay?
    public var isUpcoming: Bool
    /// From the "Was this a show?" row (not pre-checked).
    public var isQuestion: Bool
    public var kept: Bool
    public var resolved: ResolvedCandidate<Event>

    public var confidence: Double { resolved.confidence }
    public var photoCount: Int { resolved.candidate.photoCount }
    public var sources: [IngestSource] { resolved.candidate.sources }
    public var year: Int { day.year }
}

/// One year's pile on the reveal.
public struct RevealYear<Event: Sendable>: Sendable, Identifiable {
    public let year: Int
    public let cards: [RevealCard<Event>]
    public var id: Int { year }
}

/// The reveal's state, pure (DESIGN §4.2): cards stream in batch by batch, newest year first; pre-checked
/// cards are kept unless un-kept; "Was this a show?" cards wait for a yes; the counter and "Keep all N"
/// read from here. Two candidates that resolve to the same catalog show become one card.
public struct RevealBoard<Event: Sendable>: Sendable {
    public private(set) var cards: [RevealCard<Event>] = []
    /// Candidates the scan settled as already archived (not shown).
    public private(set) var alreadyArchived = 0
    public let today: ShowDay
    private var byEventKey: [String: Int] = [:]

    public init(today: ShowDay = .today()) {
        self.today = today
    }

    /// Adds a resolved batch. `describe` turns a catalog match into what the card says (headliner, venue, city).
    public mutating func absorb(_ batch: [ResolvedCandidate<Event>],
                                describe: (Event) -> (title: String, venue: String?, city: String?, day: ShowDay, endDay: ShowDay?)) {
        for r in batch {
            switch r.disposition {
            case .duplicateOfEntry:
                alreadyArchived += 1
                continue
            case .drop:
                continue
            case .autoCheck, .ask:
                break
            }
            let c = r.candidate
            var title = c.headliner ?? c.eventName ?? c.venueName ?? "A night out"
            var venue = c.venueName
            var city = c.city
            var day = c.day
            var endDay = c.endDay
            if let m = r.match {
                let d = describe(m.event)
                title = d.title
                venue = d.venue ?? venue
                city = d.city ?? city
                day = d.day
                endDay = d.endDay
                if let i = byEventKey[m.eventKey] {
                    // The same show found twice (a photo night and its calendar event): keep the surer one.
                    if r.confidence > cards[i].confidence {
                        let kept = cards[i].kept || r.disposition == .autoCheck
                        cards[i].resolved = r
                        cards[i].isQuestion = r.disposition == .ask && !kept
                        cards[i].kept = kept
                    }
                    continue
                }
            }
            let card = RevealCard(id: r.id, title: title, venue: venue, city: city, day: day, endDay: endDay,
                                  isUpcoming: (endDay ?? day) >= today, isQuestion: r.disposition == .ask,
                                  kept: r.disposition == .autoCheck, resolved: r)
            if let key = r.match?.eventKey { byEventKey[key] = cards.count }
            cards.append(card)
        }
    }

    public mutating func toggle(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].kept.toggle()
    }

    /// "Yes, keep it" on a question card.
    public mutating func confirm(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].kept = true
        cards[i].isQuestion = false
    }

    /// "Not a show": the card goes, and the returned key goes in the dismissal ledger so it never returns.
    @discardableResult
    public mutating func dismiss(_ id: UUID) -> String? {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return nil }
        let key = Deduper.dismissalKey(cards[i].resolved.candidate)
        if let k = cards[i].resolved.match?.eventKey { byEventKey[k] = nil }
        cards.remove(at: i)
        byEventKey = Dictionary(uniqueKeysWithValues: cards.enumerated().compactMap { i, c in c.resolved.match.map { ($0.eventKey, i) } })
        return key
    }

    /// Everything found: pre-checked and questions ("WE FOUND 37 NIGHTS OUT").
    public var found: Int { cards.count }
    /// What "Keep all N" keeps.
    public var keepCount: Int { cards.filter(\.kept).count }
    public var keptCards: [RevealCard<Event>] { cards.filter(\.kept) }

    /// Past, sure cards by year, newest year first, newest night first.
    public var years: [RevealYear<Event>] {
        let past = cards.filter { !$0.isUpcoming && !$0.isQuestion }
        let grouped = Dictionary(grouping: past, by: \.year)
        return grouped.keys.sorted(by: >).map { y in RevealYear(year: y, cards: grouped[y]!.sorted { $0.day > $1.day }) }
    }

    /// The calendar's upcoming shows ("Coming up"), soonest first.
    public var upcoming: [RevealCard<Event>] {
        cards.filter { $0.isUpcoming && !$0.isQuestion }.sorted { $0.day < $1.day }
    }

    /// "Was this a show?"
    public var questions: [RevealCard<Event>] {
        cards.filter(\.isQuestion).sorted { $0.day > $1.day }
    }

    /// "The earliest: Wilco, 2014."
    public var earliest: RevealCard<Event>? {
        cards.filter { !$0.isQuestion && !$0.isUpcoming }.min { $0.day < $1.day }
    }

    /// Every card came from the calendar ("WE FOUND 3 SHOWS IN YOUR CALENDAR.").
    public var calendarOnly: Bool {
        !cards.isEmpty && cards.allSatisfy { !$0.sources.contains(.photos) }
    }
}

/// Enum-only analytics values (ARCHITECTURE §6.3): counts go out as buckets, never as numbers, and
/// never with an artist, a venue or a date.
public enum IngestAnalytics {
    public static func bucket(_ n: Int) -> String {
        switch n {
        case ..<1: "0"
        case 1: "1"
        case 2...5: "2-5"
        case 6...20: "6-20"
        default: "21+"
        }
    }
}
