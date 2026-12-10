import AftieCore
import CryptoKit
import Foundation

/// A show already in the archive, as the deduper sees it (value type, built off SwiftData).
public struct ExistingShow: Sendable, Hashable {
    public var entryID: String
    /// Catalog event id: a resolved candidate that lands on it is a duplicate.
    public var eventKey: String?
    public var day: ShowDay
    public var endDay: ShowDay?
    public var venue: String?
    public var headliner: String?
    public var externalRefs: [String: String]

    public init(entryID: String, eventKey: String?, day: ShowDay, endDay: ShowDay? = nil, venue: String?, headliner: String?,
                externalRefs: [String: String] = [:]) {
        self.entryID = entryID
        self.eventKey = eventKey
        self.day = day
        self.endDay = endDay
        self.venue = venue
        self.headliner = headliner
        self.externalRefs = externalRefs
    }
}

/// Local dedupe (ARCHITECTURE §3.2 step 1), pure and fast.
///
/// - `nightKey` = day + gazetteer id (or normalised venue); `artistDayKey` = day + normalised headliner.
///   Candidates sharing either key within a batch are one night: a photo cluster, the calendar event
///   for it and a ticket become one candidate, with their evidence and sources unioned.
/// - Against the archive: same day (within a festival's days) and a venue or headliner at least 0.85
///   alike, or the same vendor id, is a duplicate.
/// - The dismissal ledger holds SHA-256 hashes of night keys: "Not a show" is never suggested again.
public enum Deduper {
    public static let fuzzyThreshold = 0.85

    public static func nightKey(_ c: IngestCandidate) -> String? {
        if let g = c.venueRef?.gazetteerID { return "\(c.day.iso)|g\(g)" }
        let v = NameNormalizer.normalize(c.venueName)
        return v.isEmpty ? nil : "\(c.day.iso)|v:\(v)"
    }

    public static func artistDayKey(_ c: IngestCandidate) -> String? {
        let a = NameNormalizer.normalize(c.headliner)
        return a.isEmpty ? nil : "\(c.day.iso)|a:\(a)"
    }

    /// What "Not a show" remembers: a one-way hash of the night, so the ledger itself says nothing
    /// readable about where the user was.
    public static func dismissalKey(_ c: IngestCandidate) -> String {
        let raw = nightKey(c) ?? artistDayKey(c) ?? "\(c.day.iso)|\(c.id.uuidString)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Collapses candidates that describe the same night. Order is kept (first occurrence wins the slot).
    public static func merge(_ candidates: [IngestCandidate]) -> [IngestCandidate] {
        var out: [IngestCandidate] = []
        var slotByKey: [String: Int] = [:]
        for c in candidates {
            let keys = [nightKey(c), artistDayKey(c)].compactMap { $0 }
            if let slot = keys.lazy.compactMap({ slotByKey[$0] }).first {
                out[slot] = combine(out[slot], c)
                for k in keys + [nightKey(out[slot]), artistDayKey(out[slot])].compactMap({ $0 }) { slotByKey[k] = slot }
            } else {
                out.append(c)
                for k in keys { slotByKey[k] = out.count - 1 }
            }
        }
        return out
    }

    /// Two descriptions of one night become one candidate: the stronger one's fields, the other's gaps filled.
    static func combine(_ a: IngestCandidate, _ b: IngestCandidate) -> IngestCandidate {
        let (first, second) = a.extraction >= b.extraction ? (a, b) : (b, a)
        var m = first
        m.sources = a.sources + b.sources.filter { !a.sources.contains($0) }
        if m.artists.isEmpty { m.artists = second.artists }
        if m.venueName == nil { m.venueName = second.venueName }
        if m.city == nil { m.city = second.city }
        if m.eventName == nil { m.eventName = second.eventName }
        if m.endDay == nil { m.endDay = second.endDay }
        if m.venueRef == nil {
            m.venueRef = second.venueRef
        } else if m.venueRef?.gazetteerID == nil {
            m.venueRef?.gazetteerID = second.venueRef?.gazetteerID
        }
        m.externalRefs = second.externalRefs.merging(first.externalRefs) { _, mine in mine }
        m.evidence = first.evidence + second.evidence.filter { !first.evidence.contains($0) }
        m.assetIDs = first.assetIDs + second.assetIDs.filter { !first.assetIDs.contains($0) }
        m.extraction = max(a.extraction, b.extraction)
        return m
    }

    /// The archive entry this candidate duplicates, if any (before any network).
    public static func duplicate(of c: IngestCandidate, in existing: [ExistingShow]) -> ExistingShow? {
        let venue = NameNormalizer.normalize(c.venueName)
        let artist = NameNormalizer.normalize(c.headliner)
        for e in existing {
            if !c.externalRefs.isEmpty, c.externalRefs.contains(where: { e.externalRefs[$0.key] == $0.value }) { return e }
            guard e.day <= c.lastDay, c.day <= (e.endDay ?? e.day) else { continue }
            if !venue.isEmpty, let ev = e.venue, Similarity.jaroWinkler(venue, NameNormalizer.normalize(ev)) >= fuzzyThreshold {
                return e
            }
            if !artist.isEmpty, let ea = e.headliner,
               Similarity.jaroWinkler(artist, NameNormalizer.normalize(ea)) >= fuzzyThreshold {
                return e
            }
        }
        return nil
    }
}

/// String similarity over normalised names (the server's artist/venue similarity is the same idea).
public enum Similarity {
    /// Jaro-Winkler, 0...1 (1 = identical). Inputs should already be normalised.
    public static func jaroWinkler(_ a: String, _ b: String) -> Double {
        if a == b { return a.isEmpty ? 0 : 1 }
        let s = Array(a.unicodeScalars), t = Array(b.unicodeScalars)
        guard !s.isEmpty, !t.isEmpty else { return 0 }
        let window = max(0, max(s.count, t.count) / 2 - 1)
        var sMatched = [Bool](repeating: false, count: s.count)
        var tMatched = [Bool](repeating: false, count: t.count)
        var matches = 0
        for i in 0..<s.count {
            let lo = max(0, i - window), hi = min(t.count - 1, i + window)
            guard lo <= hi else { continue }
            for j in lo...hi where !tMatched[j] && s[i] == t[j] {
                sMatched[i] = true
                tMatched[j] = true
                matches += 1
                break
            }
        }
        guard matches > 0 else { return 0 }
        var transpositions = 0
        var k = 0
        for i in 0..<s.count where sMatched[i] {
            while !tMatched[k] { k += 1 }
            if s[i] != t[k] { transpositions += 1 }
            k += 1
        }
        let m = Double(matches)
        let jaro = (m / Double(s.count) + m / Double(t.count) + (m - Double(transpositions) / 2) / m) / 3
        var prefix = 0
        while prefix < min(4, s.count, t.count), s[prefix] == t[prefix] { prefix += 1 }
        return jaro + Double(prefix) * 0.1 * (1 - jaro)
    }
}
