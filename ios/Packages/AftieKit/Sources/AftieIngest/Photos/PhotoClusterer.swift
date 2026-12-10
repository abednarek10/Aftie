import AftieCore
import Foundation

/// What the scanner reads from one asset: when, where and whether it's a video. Never pixels.
public struct PhotoMeta: Sendable, Hashable {
    /// `PHAsset.localIdentifier`. Stays on the phone.
    public var id: String
    public var takenAt: Date
    public var lat: Double?
    public var lng: Double?
    public var isVideo: Bool

    public init(id: String, takenAt: Date, lat: Double?, lng: Double?, isVideo: Bool = false) {
        self.id = id
        self.takenAt = takenAt
        self.lat = lat
        self.lng = lng
        self.isVideo = isVideo
    }
}

/// A cluster of photos from one evening in one place.
public struct PhotoNight: Sendable, Hashable {
    /// The evening's day (photos after midnight belong to the night before).
    public var day: ShowDay
    public var lat: Double
    public var lng: Double
    public var photos: Int
    public var videos: Int
    public var first: Date
    public var last: Date
    /// The largest distance from the centre to any photo, in metres.
    public var spreadM: Double
    /// Oldest first.
    public var assetIDs: [String]

    public var spanMinutes: Int { Int(last.timeIntervalSince(first) / 60) }
    public var count: Int { photos + videos }
}

/// Groups photos into nights out (ARCHITECTURE §3.7, CAPABILITIES #3).
///
/// - The evening window is 17:00–04:00 local; photos from midnight to 4am count toward the day before.
/// - Within an evening, photos within `radiusM` of a cluster's running centre join it (DBSCAN-lite,
///   time-ordered, so it is linear in the number of photos for a normal night).
/// - A night needs at least 3 photos, or a video and a photo. Photos without a location are skipped:
///   they can't be matched to a venue.
public enum PhotoClusterer {
    public static let eveningStartHour = 17
    public static let eveningEndHour = 4
    public static let defaultRadiusM = 300.0

    public static func nights(_ photos: [PhotoMeta], radiusM: Double = defaultRadiusM, calendar: Calendar = .current) -> [PhotoNight] {
        struct Building {
            var latSum: Double
            var lngSum: Double
            var n: Int
            var photos: Int
            var videos: Int
            var first: Date
            var last: Date
            var points: [(Double, Double)]
            var ids: [String]
            var lat: Double { latSum / Double(n) }
            var lng: Double { lngSum / Double(n) }
        }

        // Bucket by evening day number (no Calendar maths per photo beyond one component lookup).
        var byDay: [Int: [PhotoMeta]] = [:]
        for p in photos {
            guard p.lat != nil, p.lng != nil else { continue }
            let c = calendar.dateComponents([.year, .month, .day, .hour], from: p.takenAt)
            guard let y = c.year, let m = c.month, let d = c.day, let h = c.hour else { continue }
            let inEvening = h >= eveningStartHour || h < eveningEndHour
            guard inEvening else { continue }
            var dn = ShowDay(year: y, month: m, day: d).dayNumber
            if h < eveningEndHour { dn -= 1 }
            byDay[dn, default: []].append(p)
        }

        var out: [PhotoNight] = []
        for (dn, items) in byDay {
            var clusters: [Building] = []
            for p in items.sorted(by: { $0.takenAt < $1.takenAt }) {
                let lat = p.lat!, lng = p.lng!
                if let i = clusters.firstIndex(where: { Geo.distanceM($0.lat, $0.lng, lat, lng) <= radiusM }) {
                    clusters[i].latSum += lat
                    clusters[i].lngSum += lng
                    clusters[i].n += 1
                    if p.isVideo { clusters[i].videos += 1 } else { clusters[i].photos += 1 }
                    clusters[i].first = min(clusters[i].first, p.takenAt)
                    clusters[i].last = max(clusters[i].last, p.takenAt)
                    clusters[i].points.append((lat, lng))
                    clusters[i].ids.append(p.id)
                } else {
                    clusters.append(Building(latSum: lat, lngSum: lng, n: 1, photos: p.isVideo ? 0 : 1, videos: p.isVideo ? 1 : 0,
                                             first: p.takenAt, last: p.takenAt, points: [(lat, lng)], ids: [p.id]))
                }
            }
            let day = ShowDay(dayNumber: dn)
            for c in clusters where c.photos >= 3 || (c.videos >= 1 && c.photos >= 1) {
                let spread = c.points.map { Geo.distanceM(c.lat, c.lng, $0.0, $0.1) }.max() ?? 0
                out.append(PhotoNight(day: day, lat: c.lat, lng: c.lng, photos: c.photos, videos: c.videos, first: c.first,
                                      last: c.last, spreadM: spread, assetIDs: c.ids))
            }
        }
        return out.sorted { ($0.day, $0.first) > ($1.day, $1.first) }
    }

    /// A night that matches a venue becomes a candidate. Strong: at least 6 photos between 19:00 and 01:00
    /// and within 150m; otherwise the minimum rule (ARCHITECTURE §3.3).
    public static func candidates(from nights: [PhotoNight], gazetteer: VenueGazetteer, calendar: Calendar = .current) -> [IngestCandidate] {
        nights.compactMap { night in
            guard let hit = gazetteer.nearest(lat: night.lat, lng: night.lng) else { return nil }
            let strong = night.count >= 6 && hit.distanceM <= 150 && inPrimeTime(night, calendar: calendar)
            return IngestCandidate(
                source: .photos, venueName: hit.venue.name, city: hit.venue.city.isEmpty ? nil : hit.venue.city,
                venueRef: VenueRef(gazetteerID: hit.venue.id), day: night.day,
                extraction: strong ? Extraction.photoStrong : Extraction.photoMinimum,
                evidence: [.photoCluster(photos: night.photos, videos: night.videos, nightSpanMinutes: night.spanMinutes,
                                         gazetteerDistanceM: (hit.distanceM * 10).rounded() / 10)],
                assetIDs: night.assetIDs
            )
        }
    }

    /// The night reaches into 19:00–01:00 (its first or last photo is in that window).
    static func inPrimeTime(_ night: PhotoNight, calendar: Calendar) -> Bool {
        let firstHour = calendar.component(.hour, from: night.first)
        let lastHour = calendar.component(.hour, from: night.last)
        let ok: (Int) -> Bool = { $0 >= 19 || $0 < 1 }
        return ok(firstHour) || ok(lastHour)
    }
}

public enum Geo {
    /// Great-circle distance in metres (haversine).
    public static func distanceM(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lng2 - lng1) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}

public extension ShowDay {
    /// Inverse of `dayNumber` (days since 1970-01-01, proleptic Gregorian).
    init(dayNumber: Int) {
        let z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        self.init(year: m <= 2 ? y + 1 : y, month: m, day: d)
    }
}
