import AftieCore
import Foundation

/// One row in the Add sheet's results (DESIGN §4.4). Identity is the catalog event id, so the
/// same show from the local index and from the server collapses into one row.
public struct SearchRow: Identifiable, Equatable, Sendable {
    public enum Group: Int, Comparable, Sendable, CaseIterable {
        /// Shows you already have. Tapping opens the Show; it doesn't add it again.
        case yours
        /// The date decides: today or later.
        case comingUp
        case alreadyBeen

        public static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Origin: Sendable, Equatable { case local, remote, both }

    public let id: UUID
    public var group: Group
    public var title: String
    public var venue: String?
    public var city: String?
    public var day: ShowDay
    public var endDay: ShowDay?
    public var isFestival: Bool
    public var songCount: Int
    /// Set when the user already has this show.
    public var entryID: UUID?
    public var origin: Origin

    public init(id: UUID, group: Group, title: String, venue: String?, city: String?, day: ShowDay, endDay: ShowDay? = nil,
                isFestival: Bool = false, songCount: Int = 0, entryID: UUID? = nil, origin: Origin) {
        self.id = id
        self.group = group
        self.title = title
        self.venue = venue
        self.city = city
        self.day = day
        self.endDay = endDay
        self.isFestival = isFestival
        self.songCount = songCount
        self.entryID = entryID
        self.origin = origin
    }

    public var place: String? {
        let bits = [venue, city].compactMap { $0?.isEmpty == false ? $0 : nil }
        return bits.isEmpty ? nil : bits.joined(separator: " · ")
    }

    public var isYours: Bool { entryID != nil }
}

/// Merges local and remote results without moving what the user can already see (ARCHITECTURE §2.3):
/// rows already shown keep their exact positions and are only enriched; new rows land below them.
public enum SearchMerger {
    /// The date decides the group.
    public static func group(day: ShowDay, endDay: ShowDay?, today: ShowDay, mine: Bool) -> SearchRow.Group {
        if mine { return .yours }
        return (endDay ?? day) >= today ? .comingUp : .alreadyBeen
    }

    /// Fresh ordering for a new query: yours (newest first), coming up (soonest first),
    /// already been (newest first).
    public static func arrange(_ rows: [SearchRow]) -> [SearchRow] {
        rows.sorted { a, b in
            if a.group != b.group { return a.group < b.group }
            switch a.group {
            case .comingUp: return a.day != b.day ? a.day < b.day : a.title < b.title
            case .yours, .alreadyBeen: return a.day != b.day ? a.day > b.day : a.title < b.title
            }
        }
    }

    public static func row(_ doc: SearchDoc, today: ShowDay) -> SearchRow {
        SearchRow(id: doc.eventID, group: group(day: doc.day, endDay: doc.endDay, today: today, mine: doc.isMine),
                  title: doc.title, venue: doc.venue, city: doc.city, day: doc.day, endDay: doc.endDay,
                  isFestival: doc.isFestival, songCount: doc.songCount, entryID: doc.entryID, origin: .local)
    }

    /// `shown` stays exactly as it is (same ids, same order); a row that arrives again is enriched in
    /// place (song count, venue, the fact that the server knows it). Rows not shown yet are arranged
    /// among themselves and appended below.
    public static func merge(shown: [SearchRow], incoming: [SearchRow]) -> [SearchRow] {
        var byID: [UUID: SearchRow] = [:]
        var order: [UUID] = []
        for row in incoming where byID[row.id] == nil {
            byID[row.id] = row
            order.append(row.id)
        }
        var out: [SearchRow] = []
        out.reserveCapacity(shown.count + order.count)
        var seen = Set<UUID>()
        for var row in shown where !seen.contains(row.id) {
            seen.insert(row.id)
            if let fresh = byID[row.id] {
                row = enrich(row, with: fresh)
            }
            out.append(row)
        }
        let added = order.filter { !seen.contains($0) }.compactMap { byID[$0] }
        return out + arrange(added)
    }

    static func enrich(_ row: SearchRow, with fresh: SearchRow) -> SearchRow {
        var r = row
        r.songCount = max(row.songCount, fresh.songCount)
        if r.venue == nil { r.venue = fresh.venue }
        if r.city == nil { r.city = fresh.city }
        if r.entryID == nil { r.entryID = fresh.entryID }
        if row.origin != fresh.origin { r.origin = .both }
        return r
    }
}
