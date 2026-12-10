import Foundation

/// What the reveal (or a share card) does with a candidate (ARCHITECTURE §3.3).
public enum Disposition: Sendable, Equatable, Hashable {
    /// Already in the archive: hidden.
    case duplicateOfEntry(String)
    /// Pre-checked: "Keep all N" keeps it.
    case autoCheck
    /// "Was this a show?": unchecked until the user says yes.
    case ask
    /// Too weak to suggest. ARCHITECTURE's `.manualPrefill`: a share would open manual entry with it;
    /// a scan drops it, because a wrong suggestion costs more trust than a missing one.
    case drop
}

/// Confidence scoring, in one place (ARCHITECTURE §3.3). Tuned from `ingest_*` analytics (enum buckets only).
public enum Confidence {
    public struct Thresholds: Sendable, Equatable {
        /// At or above: pre-checked (with a catalog match).
        public var autoCheck: Double
        /// At or above: asked. Below: dropped.
        public var ask: Double
    }

    public static let thresholds = Thresholds(autoCheck: 0.85, ask: 0.55)

    public static let artistWeight = 0.45
    public static let venueWeight = 0.30
    public static let dateWeight = 0.25
    /// Charged when only one of artist and venue was there to compare.
    public static let thinEvidencePenalty = 0.1
    public static let corroborationStep = 0.1
    public static let corroborationCap = 0.2

    /// `0.45·artist + 0.30·venue + 0.25·date`. A component the tuple didn't carry is dropped and the
    /// weights renormalised. When neither artist nor venue could be compared, or only one could and the
    /// date isn't exact, the match is thin and pays `thinEvidencePenalty`.
    ///
    /// A photo night carries a venue and no artist: that is not thin evidence (the artist is what we're
    /// finding out), so an exact venue and day scores 1.0.
    public static func match(artistSim: Double?, venueSim: Double?, dateSim: Double) -> Double {
        var weighted = dateWeight * clamp(dateSim)
        var total = dateWeight
        if let a = artistSim {
            weighted += artistWeight * clamp(a)
            total += artistWeight
        }
        if let v = venueSim {
            weighted += venueWeight * clamp(v)
            total += venueWeight
        }
        var score = weighted / total
        let compared = (artistSim == nil ? 0 : 1) + (venueSim == nil ? 0 : 1)
        if compared == 0 || (compared == 1 && dateSim < 1) { score -= thinEvidencePenalty }
        return clamp(score)
    }

    /// +0.1 per independent source beyond the first, capped at +0.2. A catalog that lists exactly one
    /// show at that place on that day counts as one: it confirms the night happened, independently of
    /// the phone (that is what lets a strong photo night be pre-checked).
    public static func corroboration(independentSources: Int) -> Double {
        min(corroborationCap, Double(max(0, independentSources - 1)) * corroborationStep)
    }

    public static func confidence(extraction: Double, match: Double, independentSources: Int) -> Double {
        clamp(clamp(extraction) * clamp(match) + corroboration(independentSources: independentSources))
    }

    /// Without a catalog match a candidate is never pre-checked. It is asked about when its own
    /// evidence is good enough and it names a place and a day (it would be kept as a private show).
    public static func disposition(confidence: Double, hasMatch: Bool, hasVenueAndDay: Bool,
                                   thresholds: Thresholds = Confidence.thresholds) -> Disposition {
        if hasMatch {
            if confidence >= thresholds.autoCheck { return .autoCheck }
            if confidence >= thresholds.ask { return .ask }
            return .drop
        }
        return confidence >= thresholds.ask && hasVenueAndDay ? .ask : .drop
    }

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
}

/// Typical extraction confidence per source (ARCHITECTURE §3.3 table).
public enum Extraction {
    public static let vendorID = 0.98
    public static let calendarTicketAndVenue = 0.85
    public static let calendarVenue = 0.7
    public static let calendarArtistAndKeyword = 0.7
    public static let calendarKeywordOnly = 0.6
    /// ≥ 6 photos, 19:00–01:00, ≤ 150m from a gazetteer venue.
    public static let photoStrong = 0.8
    /// The minimum rule: 3 photos (or a video and a photo) within the venue's radius.
    public static let photoMinimum = 0.55
}
