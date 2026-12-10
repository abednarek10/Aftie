import Foundation

/// Strings from the DESIGN §6 copy deck that take variables. Kept here, pure, so the wording is
/// tested once and every surface (Home, Show, Add, widget) says the same thing.
public enum Copy {
    // MARK: Home (§6.3)

    /// H1: "No. 212".
    public static func masthead(count: Int) -> String { "No. \(count)" }

    /// H6–H10: the serif line under the Up next countdown, by distance.
    public static func countdownLine(start: ShowDay, today: ShowDay, doors: String? = nil, calendar: Calendar = .current) -> String {
        let days = today.days(until: start, calendar: calendar)
        switch days {
        case ..<1: return "TONIGHT. Doors \(doors ?? "~8pm")."
        case 1: return "Tomorrow. Charge your phone, not your expectations."
        case 2...7: return "This week. \(start.date(hour: 12, calendar: calendar).formatted(.dateTime.weekday(.wide)))."
        case 8...30: return "\(days) days. Start pacing yourself."
        default: return "\(days) days out. Ticket's in."
        }
    }

    /// H11: the Up next empty card.
    public enum UpNextEmpty {
        public static let kicker = "Nothing on the calendar"
        public static let title = "THE SILENCE AFTER THE ENCORE."
        public static let body = "That's a fixable problem."
        public static let cta = "Add your next show"
    }

    /// H4/H5: the first-night Home.
    public enum FirstNight {
        public static let title = "THE LIGHTS ARE DOWN."
        public static let body = "No problem. Every show belongs here. Start with the one you still talk about."
        public static let field = "Who did you last see live?"
        public static let sampleStub = "Show #1 goes here."
    }

    /// H12.
    public enum StillRinging {
        public static let title = "Still ringing"
        public static let question = "How was it?"
        public static func kept(_ showNumber: Int) -> String { "Kept. Show #\(showNumber)." }
    }

    /// H22: "{n} shows" under a year header.
    public static func showCount(_ n: Int) -> String { n == 1 ? "1 show" : "\(n) shows" }

    /// H24.
    public enum Colophon {
        public static let line = "Aftie. Private by default."
        public static let settings = "Settings & privacy"
    }

    /// H25: the foot of a just-recapped Show.
    public static func nextUp(artist: String?, days: Int?) -> String {
        guard let artist, let days else { return "Who are you seeing next?" }
        if days <= 0 { return "Next up: \(artist), tonight." }
        return "Next up: \(artist), \(days == 1 ? "1 day" : "\(days) days")."
    }

    // MARK: Add (§6.4)

    public enum Add {
        public static let kicker = "Add a show"
        public static let placeholder = "Who?"
        public static let hint = "Artist, festival or venue. Add a year for older shows: \"Phish 1997\"."
        public static let yours = "In your archive"
        public static let comingUp = "Coming up"
        public static let alreadyBeen = "Already been"
        public static let paste = "Paste ticket link"
        public static let alreadyYours = "Already yours"
        public static let offline = "You're offline. Add it by hand. It syncs when you're back."
        public static let failed = "Search hiccuped. Try again in a moment, or add it by hand."
        public static let furtherBack = "Add a year to go further back."
        public static let linkUnreadable = "Couldn't read a show from that link. Search for it, or add it by hand."
        public static func byHand(_ query: String) -> String { "Add \"\(query)\" by hand" }
        public static func noResults(_ query: String) -> String { "No dates found for \"\(query)\". Add it by hand in four taps." }
    }

    /// A12/A13: the line under the artist on the *Stamp*.
    public static func stamp(daysToGo: Int?, showNumber: Int?) -> String {
        if let daysToGo {
            if daysToGo <= 0 { return "Tonight." }
            return daysToGo == 1 ? "1 day to go." : "\(daysToGo) days to go."
        }
        if let showNumber { return "Show #\(showNumber)." }
        return "Kept."
    }

    /// A14/A15: the manual-entry status line.
    public static func manualStatus(upcoming: Bool) -> String {
        upcoming ? "Upcoming. We'll start the countdown." : "In the past. It goes in your archive."
    }

    // MARK: Show (§6.5)

    /// D1 phase kickers.
    public static func phaseKicker(_ phase: ShowPhase) -> String {
        switch phase {
        case .going: "Got tickets"
        case .countdown: "Counting down"
        case .dayOf: "Tonight"
        case .recap: "Fresh memory"
        case .archive: "In the archive"
        }
    }

    public enum Show {
        public static let doorsFootnote = "Counting to ~8pm doors until real times are out."
        public static let noSetlist = "No setlist on record for this one."
        public static let offlineSetlist = "The setlist lands when you're back online."
        public static let setlistCredit = "Setlist via setlist.fm"
        public static let undo = "Removed."
        public static let undoAction = "Undo"
        public static let menuEdit = "Edit details"
        public static let menuRate = "Rate and add a line"
        public static let menuRemove = "Remove show"
        public static func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }
    }

    // MARK: Recap (§6.6)

    public enum Recap {
        public static let kicker = "Your night"
        public static let question = "How was it?"
        public static let placeholder = "The moment you'll still talk about."
        public static let privacy = "Only you can see this."
        public static let keep = "Keep it"
        public static let save = "Save"
        public static let addLine = "Add a line"
        public static func kept(_ showNumber: Int) -> String { "Kept. Show #\(showNumber) is in the archive." }
        /// The line is capped at 280 characters; the counter appears from 240.
        public static let lineLimit = 280
        public static let counterFrom = 240
    }

    // MARK: Find my shows and the reveal (§6.2)

    public enum FindMyShows {
        public static let kicker = "Before we start"
        public static let title = "YOU'VE BEEN TO MORE SHOWS THAN YOU REMEMBER."
        public static let body = "Aftie can find them in your photos and calendar. We look at when and where, on your phone. Nothing is uploaded."
        public static let primary = "Find my shows"
        public static let secondary = "I'll add them myself"
        public static let finePrint = "You can change this any time in Settings."
    }

    public enum Reveal {
        public static let scanning = "Reading your photos and calendar. On your phone."
        public static let scanningCalendar = "Reading your calendar. On your phone."
        public static let comingUp = "Coming up"
        public static let questions = "Was this a show?"
        public static let yes = "Yes, keep it"
        public static let no = "Not a show"
        public static let limited = "You shared some photos, not all. Pick photos from a night out and we'll find the show."
        public static let pickPhotos = "Pick photos"
        public static let zeroTitle = "NOTHING OBVIOUS IN YOUR PHOTOS."
        public static let zeroBody = "Your shows are still out there. Start with the one you still talk about."
        public static let gotMore = "Got more?"
        public static let gotMoreLine = "setlist.fm username · Share a spreadsheet · Search"
        public static let error = "The scan stopped. Your phone may be busy. Try again."
        public static let tryAgain = "Try again"
        public static let offline = "Details when you're back online"
        public static let photosOff = "Photos are off for Aftie, so we read your calendar only. Turn them on in Settings."
        public static let calendarOff = "Calendar is off for Aftie. Turn it on in Settings to find upcoming shows."
        public static let openSettings = "Open Settings"
        public static let done = "Done"

        /// R2 / R3: "WE FOUND 37 NIGHTS OUT." / "WE FOUND 3 SHOWS IN YOUR CALENDAR."
        public static func counter(_ n: Int, calendarOnly: Bool = false) -> String {
            if calendarOnly { return n == 1 ? "WE FOUND ONE SHOW IN YOUR CALENDAR." : "WE FOUND \(n) SHOWS IN YOUR CALENDAR." }
            return n == 1 ? "WE FOUND ONE NIGHT OUT." : "WE FOUND \(n) NIGHTS OUT."
        }

        /// R4: "The earliest: Wilco, 2014."
        public static func earliest(_ title: String, year: Int) -> String { "The earliest: \(title), \(year)." }

        /// R6: "Keep all 34"
        public static func keepAll(_ n: Int) -> String { n == 1 ? "Keep it" : "Keep all \(n)" }

        /// R9: "14 photos that night"
        public static func evidence(photos: Int) -> String? {
            guard photos > 0 else { return nil }
            return photos == 1 ? "1 photo that night" : "\(photos) photos that night"
        }

        /// R13: "34 shows. Your archive is open."
        public static func stack(_ n: Int) -> String { n == 1 ? "1 show. Your archive is open." : "\(n) shows. Your archive is open." }
    }

    /// Aftie Plus (DECISIONS D1): the first year of history is free; Plus reaches back further. One quiet
    /// row, no countdowns, no "last chance", never in the way of keeping what was found.
    public enum Plus {
        public static let kicker = "Aftie Plus"
        public static let line = "We looked back a year, on the house. Aftie Plus goes all the way back to your first show."
        public static let action = "About Aftie Plus"
        public static let soon = "Aftie Plus opens soon. Your first year stays free, always."
    }

    /// "Got more?" on Home while the archive is small (DESIGN §1, N6).
    public enum GotMore {
        public static let title = "Got more?"
        public static let scan = "Scan photos and calendar"
        public static let scanAgain = "Scan photos and calendar again"
        public static let search = "Search"
        public static let photosOff = "Photos are off for Aftie. Turn them on in Settings and we'll look again."
    }

    // MARK: Settings (§6.9)

    public enum Settings {
        public static let title = "Settings & privacy"
        public static let privacy = [
            "Your shows are private. Only you can see them.",
            "Your photos never leave your phone unless you share a card.",
            "We never sell your data. Not to anyone, not ever.",
            "No ads. No trackers.",
        ]
        public static let bringInMore = "Bring in more shows"
        /// T7, updated for DECISIONS D12 (photo references sync as an opaque iCloud Photos id).
        public static let photosNote = "Your photos never leave your library. Aftie keeps a pointer to each one, so they find their show again on a new iPhone."
        public static let signOut = "Sign out"
        public static let signOutNote = "Your shows stay safe in your account. This phone forgets them."
        public static let credits = "Listings from Ticketmaster. Setlists from setlist.fm. Artist data from MusicBrainz."
    }
}
