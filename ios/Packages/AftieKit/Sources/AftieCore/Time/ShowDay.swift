import Foundation

/// A calendar day with no time zone, mirroring Postgres `date` ("yyyy-MM-dd").
/// Shows are booked by day; we never want a 9pm show in New York to slide to
/// "tomorrow" because a device or server is in UTC.
public struct ShowDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses "yyyy-MM-dd".
    public init?(iso: String) {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    public static func today(_ now: Date = .now, calendar: Calendar = .current) -> ShowDay {
        ShowDay(now, calendar: calendar)
    }

    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public var description: String { iso }

    /// The instant this day starts at `hour:minute` in `calendar`'s time zone.
    public func date(hour: Int = 0, minute: Int = 0, calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    public func adding(days: Int, calendar: Calendar = .current) -> ShowDay {
        ShowDay(calendar.date(byAdding: .day, value: days, to: date(hour: 12, calendar: calendar))!, calendar: calendar)
    }

    /// Whole calendar days from `self` to `other` (positive if `other` is later).
    public func days(until other: ShowDay, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: date(hour: 12, calendar: calendar), to: other.date(hour: 12, calendar: calendar)).day!
    }

    public static func < (a: ShowDay, b: ShowDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    // Codable as the bare ISO string, matching Postgres/PostgREST.
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = ShowDay(iso: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(s)"))
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }
}

public extension ShowDay {
    /// Days since 1970-01-01 in the proleptic Gregorian calendar, by arithmetic alone (no `Calendar`),
    /// for hot loops such as ranking thousands of search docs. `b.dayNumber - a.dayNumber` equals
    /// `a.days(until: b)` for any calendar without skipped days.
    var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
