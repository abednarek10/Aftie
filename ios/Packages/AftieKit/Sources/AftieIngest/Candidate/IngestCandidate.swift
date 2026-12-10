import AftieCore
import Foundation

/// Where a candidate came from. The raw value is the server's `entry_origin` (DATA_MODEL §5.3), so a
/// kept candidate's provenance is written as-is.
public enum IngestSource: String, Sendable, Hashable, Codable, CaseIterable {
    case search, manual, link, photos, calendar, setlistfm, csv, share, siri
}

/// A venue the device recognised without the network: a gazetteer row, plus any vendor ids we know.
/// Never photo coordinates.
public struct VenueRef: Sendable, Hashable, Codable {
    public var gazetteerID: Int?
    /// "ticketmaster": "KovZ9177...", "setlistfm": "..."
    public var external: [String: String]

    public init(gazetteerID: Int? = nil, external: [String: String] = [:]) {
        self.gazetteerID = gazetteerID
        self.external = external
    }
}

/// Why the pipeline believes in a candidate (ARCHITECTURE §3.1). Local only: it explains a card on the
/// phone ("14 photos that night") and is never encoded into a request (`ResolveTuple` is built from a
/// whitelist of fields instead).
public enum Evidence: Sendable, Hashable, Codable {
    case photoCluster(photos: Int, videos: Int, nightSpanMinutes: Int, gazetteerDistanceM: Double)
    case calendar(titleMatched: Bool, locationMatched: Bool, ticketKeyword: Bool)
    case structured
    case userTyped
}

/// One possible show, from any source, before it is resolved against the catalog.
public struct IngestCandidate: Sendable, Hashable, Identifiable {
    public let id: UUID
    /// Every source that found this night (more than one after dedupe merges a photo night and a calendar event).
    public var sources: [IngestSource]
    /// Billing order if known; empty when the source only knows the place (a photo night).
    public var artists: [String]
    public var eventName: String?
    public var venueName: String?
    public var city: String?
    public var venueRef: VenueRef?
    public var day: ShowDay
    public var endDay: ShowDay?
    public var externalRefs: [String: String]
    /// 0...1: how sure we are of the fields themselves (ARCHITECTURE §3.3 table).
    public var extraction: Double
    public var evidence: [Evidence]
    /// `PHAsset.localIdentifier`s of the night's photos, oldest first. Local only.
    public var assetIDs: [String]

    public init(id: UUID = UUID(), source: IngestSource, artists: [String] = [], eventName: String? = nil,
                venueName: String? = nil, city: String? = nil, venueRef: VenueRef? = nil, day: ShowDay, endDay: ShowDay? = nil,
                externalRefs: [String: String] = [:], extraction: Double, evidence: [Evidence] = [], assetIDs: [String] = []) {
        self.id = id
        self.sources = [source]
        self.artists = artists
        self.eventName = eventName
        self.venueName = venueName
        self.city = city
        self.venueRef = venueRef
        self.day = day
        self.endDay = endDay
        self.externalRefs = externalRefs
        self.extraction = extraction
        self.evidence = evidence
        self.assetIDs = assetIDs
    }

    public var source: IngestSource { sources.first ?? .manual }
    public var headliner: String? { artists.first }
    public var lastDay: ShowDay { endDay ?? day }

    public var photoCount: Int {
        evidence.reduce(0) { n, e in
            if case let .photoCluster(photos, videos, _, _) = e { return n + photos + videos }
            return n
        }
    }

    /// The only facts that leave the phone for this candidate (ARCHITECTURE §3.4): an artist and/or a
    /// venue name, a city, a vendor venue id and the day. No coordinates, counts, times or calendar text.
    public var tuple: ResolveTuple {
        var ext: ResolveTuple.VenueExt?
        if let id = venueRef?.external["ticketmaster"] {
            ext = .init(source: "ticketmaster", id: id)
        } else if let id = venueRef?.external["setlistfm"] {
            ext = .init(source: "setlistfm", id: id)
        }
        return ResolveTuple(artist: headliner, venue: venueName, city: city, venueExt: ext, day: day)
    }
}

/// `POST events/resolve` tuple (supabase/functions/_shared/resolve.ts `parseTuple`).
public struct ResolveTuple: Sendable, Hashable, Encodable {
    public struct VenueExt: Sendable, Hashable, Encodable {
        public let source: String
        public let id: String

        public init(source: String, id: String) {
            self.source = source
            self.id = id
        }
    }

    public var artist: String?
    public var venue: String?
    public var city: String?
    public var venueExt: VenueExt?
    public var day: ShowDay

    public init(artist: String? = nil, venue: String? = nil, city: String? = nil, venueExt: VenueExt? = nil, day: ShowDay) {
        self.artist = artist?.trimmedNonEmpty
        self.venue = venue?.trimmedNonEmpty
        self.city = city?.trimmedNonEmpty
        self.venueExt = venueExt
        self.day = day
    }

    /// The server needs an artist, a venue or a venue id besides the day.
    public var isResolvable: Bool { artist != nil || venue != nil || venueExt != nil }

    enum CodingKeys: String, CodingKey {
        case artist, venue, city, day
        case venueExt = "venue_ext"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(artist, forKey: .artist)
        try c.encodeIfPresent(venue, forKey: .venue)
        try c.encodeIfPresent(city, forKey: .city)
        try c.encodeIfPresent(venueExt, forKey: .venueExt)
        try c.encode(day.iso, forKey: .day)
    }
}

/// One scored catalog match for a tuple, as `/resolve` returns it (`artist_sim`, `venue_sim`, `date_sim`).
/// `Event` is the app's catalog DTO; the package only needs its key.
public struct CatalogMatch<Event: Sendable>: Sendable {
    public var event: Event
    /// Stable catalog id (the event id), for "already in your archive" and cross-batch dedupe.
    public var eventKey: String
    public var artistSim: Double?
    public var venueSim: Double?
    public var dateSim: Double

    public init(event: Event, eventKey: String, artistSim: Double?, venueSim: Double?, dateSim: Double) {
        self.event = event
        self.eventKey = eventKey
        self.artistSim = artistSim
        self.venueSim = venueSim
        self.dateSim = dateSim
    }

    public var score: Double { Confidence.match(artistSim: artistSim, venueSim: venueSim, dateSim: dateSim) }
}

/// A candidate after resolution and scoring (ARCHITECTURE §3.1).
public struct ResolvedCandidate<Event: Sendable>: Sendable, Identifiable {
    public var candidate: IngestCandidate
    public var match: CatalogMatch<Event>?
    public var alternatives: [CatalogMatch<Event>]
    public var confidence: Double
    public var disposition: Disposition
    /// The catalog lookup didn't happen (offline, or the server failed): the card shows the venue and
    /// the date and finishes when the phone is back online.
    public var unresolved: Bool

    public var id: UUID { candidate.id }

    public init(candidate: IngestCandidate, match: CatalogMatch<Event>?, alternatives: [CatalogMatch<Event>] = [],
                confidence: Double, disposition: Disposition, unresolved: Bool = false) {
        self.candidate = candidate
        self.match = match
        self.alternatives = alternatives
        self.confidence = confidence
        self.disposition = disposition
        self.unresolved = unresolved
    }
}

extension String {
    var trimmedNonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
