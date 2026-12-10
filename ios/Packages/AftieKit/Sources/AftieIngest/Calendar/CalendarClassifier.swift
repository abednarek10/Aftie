import AftieCore
import Foundation

/// What the scanner reads from one calendar event. Title and location are looked at on the phone and
/// never leave it; notes are not read at all.
public struct CalendarEventMeta: Sendable, Hashable {
    public var id: String
    public var title: String
    public var location: String?
    public var start: Date
    public var end: Date?
    public var isAllDay: Bool

    public init(id: String, title: String, location: String? = nil, start: Date, end: Date? = nil, isAllDay: Bool = false) {
        self.id = id
        self.title = title
        self.location = location
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
    }
}

/// Finds concerts in a calendar (CAPABILITIES #9, ARCHITECTURE §3.7), on the phone.
///
/// Signals: a gazetteer venue named in the location or the title, a known artist in the title (the
/// archive's own artists), and ticketing words ("Ticketmaster", "doors", "tour", "gig", "festival"...).
/// Ordinary life ("standup", "dentist", "flight") vetoes anything weaker than a ticket at a known venue.
/// The result carries only an artist and/or a gazetteer venue name and the day: a calendar location
/// that isn't a known venue (a home address, say) is never sent anywhere.
public enum CalendarClassifier {
    public struct Signals: Sendable, Equatable {
        public var venue: GazetteerVenue?
        public var venueInLocation: Bool
        public var artist: String?
        public var knownArtist: Bool
        public var ticketKeyword: Bool
        public var vetoed: Bool
        public var evening: Bool
    }

    static let ticketWords = [
        "ticketmaster", "live nation", "axs", "dice", "eventbrite", "see tickets", "seetickets", "ticketweb", "gigantic",
        "skiddle", "songkick", "bandsintown", "resident advisor", "etix", "tixr", "doors", "tour", "concert", "gig",
        "festival", "fest", "live at", "in concert", "headline", "support", "tickets", "ticket", "setlist", "show at",
    ]
    static let vetoWords = [
        "meeting", "standup", "stand up", "sync", "1 1", "one on one", "interview", "dentist", "doctor", "appointment",
        "call", "zoom", "teams", "webinar", "flight", "check in", "hotel", "birthday", "lunch", "breakfast", "gym",
        "yoga", "class", "school", "pickup", "pick up", "review", "deadline", "payday", "rent", "haircut", "vet",
    ]
    /// Words stripped from a title to leave the artist ("Wet Leg concert" -> "Wet Leg").
    static let fillerWords: Set<String> = [
        "concert", "gig", "show", "live", "tickets", "ticket", "tour", "world", "in", "at", "the", "tonight", "doors",
        "event", "presents", "featuring", "feat", "with", "plus", "special", "guests", "guest", "support", "headline",
    ]

    public static func signals(_ e: CalendarEventMeta, gazetteer: VenueGazetteer, knownArtists: Set<String>,
                               calendar: Calendar = .current) -> Signals {
        let title = NameNormalizer.normalize(e.title)
        let location = NameNormalizer.normalize(e.location)
        let locHit = location.isEmpty ? nil : gazetteer.venues(mentionedIn: location).first
        let titleHit = locHit == nil ? gazetteer.venues(mentionedIn: title).first : nil
        let venue = locHit ?? titleHit
        let padded = " \(title) \(location) "
        let ticket = ticketWords.contains { padded.contains(" \(NameNormalizer.normalize($0)) ") }
        let veto = vetoWords.contains { " \(title) ".contains(" \($0) ") }
        let hour = calendar.component(.hour, from: e.start)
        let evening = e.isAllDay || hour >= 17 || hour < 2

        var artist = guessArtist(e.title, venue: venue)
        var known = false
        if let a = artist, knownArtists.contains(NameNormalizer.normalize(a)) {
            known = true
        } else if let hit = knownArtists.first(where: { !$0.isEmpty && " \(title) ".contains(" \($0) ") }) {
            known = true
            artist = artist ?? hit
        }
        return Signals(venue: venue, venueInLocation: locHit != nil, artist: artist, knownArtist: known, ticketKeyword: ticket,
                       vetoed: veto, evening: evening)
    }

    /// A candidate, or nil when it doesn't look like a show.
    public static func classify(_ e: CalendarEventMeta, gazetteer: VenueGazetteer, knownArtists: Set<String> = [],
                                calendar: Calendar = .current) -> IngestCandidate? {
        let s = signals(e, gazetteer: gazetteer, knownArtists: knownArtists, calendar: calendar)
        let extraction: Double
        switch (s.venue != nil, s.ticketKeyword, s.knownArtist) {
        case (true, true, _): extraction = Extraction.calendarTicketAndVenue
        case (true, false, true): extraction = Extraction.calendarTicketAndVenue
        case (true, false, false): extraction = Extraction.calendarVenue
        case (false, true, true): extraction = Extraction.calendarArtistAndKeyword
        case (false, false, true): extraction = Extraction.calendarKeywordOnly
        case (false, true, false):
            // Only a ticket word and a guessed name: short names only, so a long calendar title is never
            // mistaken for an artist and sent to the catalog.
            let words = s.artist.map { NameNormalizer.tokens($0).count } ?? 0
            extraction = (1...5).contains(words) ? Extraction.calendarKeywordOnly : 0
        case (false, false, false): extraction = 0
        }
        guard extraction > 0 else { return nil }
        // Ordinary life wins over anything short of a ticket at a known venue.
        if s.vetoed && !(s.venue != nil && s.ticketKeyword) { return nil }
        // Shows happen at night. A daytime event needs a known artist, or a ticket at a venue named in its
        // location (a matinee); "Royal Albert Hall tour" at 10am is a tour of the building.
        if !s.evening && !s.knownArtist && !(s.ticketKeyword && s.venueInLocation) { return nil }

        let day = ShowDay(e.start, calendar: calendar)
        var endDay: ShowDay?
        if let end = e.end {
            // All-day events end at the next midnight; a multi-day event is a festival run.
            let last = ShowDay(end.addingTimeInterval(e.isAllDay ? -1 : 0), calendar: calendar)
            if last > day { endDay = last }
        }
        return IngestCandidate(
            source: .calendar,
            artists: s.artist.map { [$0] } ?? [],
            venueName: s.venue?.name,
            city: s.venue.flatMap { $0.city.isEmpty ? nil : $0.city },
            venueRef: s.venue.map { VenueRef(gazetteerID: $0.id) },
            day: day,
            endDay: endDay,
            extraction: extraction,
            evidence: [.calendar(titleMatched: s.knownArtist || titleVenueMatched(s), locationMatched: s.venueInLocation,
                                 ticketKeyword: s.ticketKeyword)]
        )
    }

    public static func candidates(_ events: [CalendarEventMeta], gazetteer: VenueGazetteer, knownArtists: Set<String> = [],
                                  calendar: Calendar = .current) -> [IngestCandidate] {
        events.compactMap { classify($0, gazetteer: gazetteer, knownArtists: knownArtists, calendar: calendar) }
    }

    static func titleVenueMatched(_ s: Signals) -> Bool { s.venue != nil && !s.venueInLocation }

    /// Stripped from the ends of a guessed name; not "." ("Fontaines D.C.") or "!" inside a name.
    static let trimmable = CharacterSet(charactersIn: "!?:;,-–—|•·*\"'“”‘’")

    /// The artist in a title: "Wet Leg at O2 Academy Brixton", "Wet Leg @ Brixton", "Concert: Wet Leg",
    /// "Ticketmaster: Wet Leg - Brixton", "Wet Leg live", "Wet Leg (doors 7pm)". Nil if nothing is left.
    public static func guessArtist(_ rawTitle: String, venue: GazetteerVenue?) -> String? {
        var t = rawTitle
        // Bracketed asides: "(doors 7pm)", "[tickets]".
        t = t.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        // "Ticketmaster: X", "Concert: X", "Gig - X": keep what follows a leading label.
        if let r = t.range(of: #"^\s*[^:]{1,24}:\s*"#, options: .regularExpression) {
            let label = NameNormalizer.normalize(String(t[r]))
            if ticketWords.contains(where: { label.contains(NameNormalizer.normalize($0)) }) || fillerWords.contains(label) {
                t.removeSubrange(r)
            }
        }
        // "X at V", "X @ V", "X live at V", "X - V", "X | V", "X, V": keep X.
        for sep in [#"\s+@\s*"#, #"\s+live at\s+"#, #"\s+at\s+(the\s+)?"#, #"\s+[-–—|]\s+"#, #",\s+"#] {
            if let r = t.range(of: sep, options: [.regularExpression, .caseInsensitive]) {
                t = String(t[..<r.lowerBound])
                break
            }
        }
        if let venue {
            t = t.replacingOccurrences(of: venue.name, with: " ", options: .caseInsensitive)
        }
        // Drop filler words from both ends ("Wet Leg concert", "Concert Wet Leg tickets").
        var words = t.split(whereSeparator: \.isWhitespace).map(String.init)
        while let w = words.last, fillerWords.contains(NameNormalizer.normalize(w)) || NameNormalizer.normalize(w).isEmpty { words.removeLast() }
        while let w = words.first, fillerWords.contains(NameNormalizer.normalize(w)) || NameNormalizer.normalize(w).isEmpty { words.removeFirst() }
        let artist = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(trimmable))
        guard artist.count >= 2, artist.count <= 80 else { return nil }
        // A title that is only ordinary words is not an artist.
        let norm = NameNormalizer.normalize(artist)
        if vetoWords.contains(where: { " \(norm) ".contains(" \($0) ") }) { return nil }
        return artist
    }
}
