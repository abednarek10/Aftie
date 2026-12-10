import Foundation

/// One music venue in the bundled gazetteer.
public struct GazetteerVenue: Sendable, Hashable, Identifiable {
    /// A venue's size class sets how far from it a photo night may be and still be "at" it.
    public enum Kind: String, Sendable, CaseIterable {
        case club, venue, arena, stadium, amphitheatre, festival

        /// Match radius in metres: a club is a doorway; a festival is a field.
        public var radiusM: Double {
            switch self {
            case .club: 150
            case .venue: 200
            case .arena: 300
            case .stadium: 400
            case .amphitheatre: 400
            case .festival: 900
            }
        }
    }

    public let id: Int
    public let name: String
    public let lat: Double
    public let lng: Double
    public let city: String
    public let country: String
    public let kind: Kind

    public init(id: Int, name: String, lat: Double, lng: Double, city: String = "", country: String = "", kind: Kind = .venue) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lng = lng
        self.city = city
        self.country = country
        self.kind = kind
    }
}

/// The on-device venue index (ARCHITECTURE §2.6, CAPABILITIES #3), bundled as `venues.tsv` and built by
/// `scripts/build-gazetteer.py`. Two questions, both answered on the phone:
/// - `nearest(lat:lng:)`: which venue is this photo night at? A grid of 0.01° cells, so a lookup touches
///   a few dozen venues, never the whole list.
/// - `venues(mentionedIn:)`: which venue does this calendar text name?
public struct VenueGazetteer: Sendable {
    public let venues: [GazetteerVenue]
    private let grid: [Cell: [Int]]
    /// First normalised token -> (venue index, all tokens).
    private let byFirstToken: [String: [(Int, [String])]]
    private let maxRadiusM: Double

    struct Cell: Hashable, Sendable {
        let lat: Int
        let lng: Int
    }

    static let cellDegrees = 0.01
    /// "Lexington Avenue" is a street, not The Lexington.
    static let streetWords: Set<String> = ["avenue", "ave", "street", "st", "road", "rd", "lane", "ln", "way", "place", "pl",
                                           "square", "sq", "boulevard", "blvd", "drive", "dr", "court", "ct", "terrace", "station"]

    public init(venues: [GazetteerVenue]) {
        self.venues = venues
        var grid: [Cell: [Int]] = [:]
        var names: [String: [(Int, [String])]] = [:]
        for (i, v) in venues.enumerated() {
            grid[Self.cell(v.lat, v.lng), default: []].append(i)
            let tokens = NameNormalizer.tokens(v.name)
            if let first = tokens.first { names[first, default: []].append((i, tokens)) }
        }
        self.grid = grid
        self.byFirstToken = names
        self.maxRadiusM = venues.map(\.kind.radiusM).max() ?? 0
    }

    /// Parses the bundled format: `id \t name \t lat \t lng \t city \t country \t kind`, `#` comments.
    public init(tsv: String) {
        var out: [GazetteerVenue] = []
        for line in tsv.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 7, let id = Int(f[0]), let lat = Double(f[2]), let lng = Double(f[3]) else { continue }
            out.append(GazetteerVenue(id: id, name: String(f[1]), lat: lat, lng: lng, city: String(f[4]), country: String(f[5]),
                                      kind: GazetteerVenue.Kind(rawValue: String(f[6])) ?? .venue))
        }
        self.init(venues: out)
    }

    /// The gazetteer shipped in the app (empty if the resource is missing, so a scan finds nothing rather than crashing).
    public static let bundled: VenueGazetteer = {
        guard let url = Bundle.module.url(forResource: "venues", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return VenueGazetteer(venues: []) }
        return VenueGazetteer(tsv: text)
    }()

    public var count: Int { venues.count }

    public func venue(id: Int) -> GazetteerVenue? { venues.first { $0.id == id } }

    public func venue(named name: String) -> GazetteerVenue? {
        let n = NameNormalizer.normalize(name)
        return venues.first { NameNormalizer.normalize($0.name) == n }
    }

    static func cell(_ lat: Double, _ lng: Double) -> Cell {
        Cell(lat: Int((lat / cellDegrees).rounded(.down)), lng: Int((lng / cellDegrees).rounded(.down)))
    }

    /// The closest venue whose match radius (plus `slackM` for the spread of a crowd's photos) covers the point.
    public func nearest(lat: Double, lng: Double, slackM: Double = 0) -> (venue: GazetteerVenue, distanceM: Double)? {
        guard !venues.isEmpty else { return nil }
        let reach = maxRadiusM + slackM
        let latSpan = Int((reach / 111_000 / Self.cellDegrees).rounded(.up))
        let metresPerLngDegree = max(1_000, 111_000 * cos(lat * .pi / 180))
        let lngSpan = Int((reach / metresPerLngDegree / Self.cellDegrees).rounded(.up))
        let centre = Self.cell(lat, lng)
        var best: (GazetteerVenue, Double)?
        for dLat in -latSpan...latSpan {
            for dLng in -lngSpan...lngSpan {
                for i in grid[Cell(lat: centre.lat + dLat, lng: centre.lng + dLng)] ?? [] {
                    let v = venues[i]
                    let d = Geo.distanceM(lat, lng, v.lat, v.lng)
                    guard d <= v.kind.radiusM + slackM else { continue }
                    if best == nil || d < best!.1 { best = (v, d) }
                }
            }
        }
        return best.map { (venue: $0.0, distanceM: $0.1) }
    }

    /// Venues named in free text (a calendar title or location), longest names first.
    ///
    /// One-word names ("Metro", "Fabric", "Vega") are too ordinary to trust anywhere in a sentence, so
    /// they count only when the text starts with them (a calendar *location* of "Metro, 3730 N Clark") and
    /// aren't followed by a street word.
    public func venues(mentionedIn text: String) -> [GazetteerVenue] {
        let tokens = NameNormalizer.tokens(text)
        guard !tokens.isEmpty else { return [] }
        var hits: [(Int, Int)] = [] // (venue index, token length)
        for start in tokens.indices {
            for (i, name) in byFirstToken[tokens[start]] ?? [] {
                guard start + name.count <= tokens.count, Array(tokens[start..<(start + name.count)]) == name else { continue }
                if name.count == 1 {
                    let next = start + 1 < tokens.count ? tokens[start + 1] : ""
                    if start != 0 || name[0].count < 4 || Self.streetWords.contains(next) { continue }
                }
                hits.append((i, name.count))
            }
        }
        var seen = Set<Int>()
        return hits.sorted { $0.1 > $1.1 }.compactMap { hit in
            seen.insert(hit.0).inserted ? venues[hit.0] : nil
        }
    }
}
