import Foundation

/// The lifecycle of a show: GOING → COUNTDOWN → DAY-OF → RECAP → ARCHIVE.
/// Pure functions only — shared by the app, the widget, and (later) Live Activities.
public enum ShowPhase: String, Codable, Sendable {
    case going      // ticket bought, show is far off
    case countdown  // inside the countdown window
    case dayOf      // today is (one of) the show day(s)
    case recap      // it happened; waiting for a rating/caption
    case archive    // recapped (or old enough to just be history)
}

public enum EntryStatus: String, Codable, Sendable, CaseIterable {
    case going
    case attended
}

public enum ShowLifecycle {
    /// Shows within this many days are "in countdown".
    public static let countdownWindowDays = 30
    /// We assume doors at ~8pm local when no time is known. Countdown targets this.
    public static let assumedDoorsHour = 20

    /// `going` flips to `attended` the day *after* the show (or festival) ends.
    public static func shouldPromote(status: EntryStatus, start: ShowDay, end: ShowDay?, today: ShowDay) -> Bool {
        status == .going && today > (end ?? start)
    }

    public static func phase(
        status: EntryStatus,
        start: ShowDay,
        end: ShowDay?,
        isRecapped: Bool,
        today: ShowDay,
        calendar: Calendar = .current
    ) -> ShowPhase {
        let last = end ?? start
        if status == .attended || today > last {
            return isRecapped ? .archive : .recap
        }
        if today >= start { return .dayOf }
        return today.days(until: start, calendar: calendar) <= countdownWindowDays ? .countdown : .going
    }

    /// The instant the countdown targets.
    public static func doors(on day: ShowDay, calendar: Calendar = .current) -> Date {
        day.date(hour: assumedDoorsHour, calendar: calendar)
    }
}

/// A broken-down countdown, e.g. 12d 4h 9m 31s.
public struct Countdown: Equatable, Sendable {
    public let days: Int
    public let hours: Int
    public let minutes: Int
    public let seconds: Int

    public init(days: Int, hours: Int, minutes: Int, seconds: Int) {
        self.days = days
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }

    /// nil once `target` has passed.
    public static func until(_ target: Date, from now: Date) -> Countdown? {
        let total = Int(target.timeIntervalSince(now).rounded(.down))
        guard total > 0 else { return nil }
        return Countdown(days: total / 86_400, hours: (total % 86_400) / 3_600, minutes: (total % 3_600) / 60, seconds: total % 60)
    }

    public var totalHours: Int { days * 24 + hours }
}

/// What a countdown surface (home hero, widget, future Live Activity) should say right now.
public enum CountdownDisplay: Equatable, Sendable {
    case days(Int, hours: Int)          // "12 days · 4 hrs"
    case hours(Int, minutes: Int)       // "14 hrs · 9 min" (under a day out)
    case tonight(doorsIn: Countdown?)   // day-of, before/after doors
    case festivalDay(Int, of: Int)      // "Day 2 of 3"
    case done

    public static func make(start: ShowDay, end: ShowDay?, now: Date, calendar: Calendar = .current) -> CountdownDisplay {
        let today = ShowDay(now, calendar: calendar)
        let last = end ?? start
        if today > last { return .done }
        if today >= start {
            if let end, end > start {
                return .festivalDay(start.days(until: today, calendar: calendar) + 1, of: start.days(until: end, calendar: calendar) + 1)
            }
            return .tonight(doorsIn: Countdown.until(ShowLifecycle.doors(on: start, calendar: calendar), from: now))
        }
        guard let c = Countdown.until(ShowLifecycle.doors(on: start, calendar: calendar), from: now) else { return .done }
        return c.days >= 1 ? .days(c.days, hours: c.hours) : .hours(c.hours, minutes: c.minutes)
    }

    /// Big number + unit, for the hero numeral on small surfaces.
    public var headline: (value: String, unit: String) {
        switch self {
        case let .days(d, _): return ("\(d)", d == 1 ? "DAY" : "DAYS")
        case let .hours(h, _): return ("\(h)", h == 1 ? "HR" : "HRS")
        case .tonight: return ("TONIGHT", "")
        case let .festivalDay(d, n): return ("DAY \(d)", "OF \(n)")
        case .done: return ("—", "")
        }
    }

    /// Secondary line.
    public var detail: String {
        switch self {
        case let .days(_, h): return h == 0 ? "until doors" : "+ \(h) hr\(h == 1 ? "" : "s") until doors"
        case let .hours(_, m): return "+ \(m) min until doors"
        case let .tonight(c?): return c.hours > 0 ? "doors in ~\(c.hours) hr\(c.hours == 1 ? "" : "s")" : "doors in ~\(c.minutes) min"
        case .tonight(nil): return "it's happening"
        case .festivalDay: return "festival in progress"
        case .done: return "that's a wrap"
        }
    }
}
