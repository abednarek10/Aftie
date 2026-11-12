import Foundation

/// The tiny, privacy-minimal payload the app shares with the widget through the App Group.
/// Contains only what the widget renders. Also the seed for Live Activities later:
/// `NextShow` is deliberately shaped like future `ActivityAttributes` content state.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct NextShow: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let title: String        // headliner or festival name
        public let venue: String?
        public let city: String?
        public let startsOn: ShowDay
        public let endsOn: ShowDay?

        public init(id: UUID, title: String, venue: String?, city: String?, startsOn: ShowDay, endsOn: ShowDay?) {
            self.id = id
            self.title = title
            self.venue = venue
            self.city = city
            self.startsOn = startsOn
            self.endsOn = endsOn
        }
    }

    /// Up to a handful of upcoming shows, soonest first, so the widget can roll over to
    /// the next one on its own after a show passes — without the app being opened.
    public var upcoming: [NextShow]
    public var attendedCount: Int
    public var generatedAt: Date

    public init(upcoming: [NextShow], attendedCount: Int, generatedAt: Date = .now) {
        self.upcoming = upcoming
        self.attendedCount = attendedCount
        self.generatedAt = generatedAt
    }

    public static let empty = WidgetSnapshot(upcoming: [], attendedCount: 0, generatedAt: .distantPast)

    /// The show the widget should feature at `date`.
    public func featured(at date: Date, calendar: Calendar = .current) -> NextShow? {
        let today = ShowDay(date, calendar: calendar)
        return upcoming.first { today <= ($0.endsOn ?? $0.startsOn) }
    }
}

public enum SharedStore {
    public static let appGroupID = "group.com.aftie.shared"
    public static let widgetKind = "AftieCountdownWidget"
    private static let snapshotKey = "widget.snapshot.v1"

    static var defaults: UserDefaults { UserDefaults(suiteName: appGroupID) ?? .standard }

    public static func readSnapshot() -> WidgetSnapshot {
        guard let data = defaults.data(forKey: snapshotKey),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return .empty }
        return snap
    }

    public static func write(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: snapshotKey)
    }

    public static func clear() {
        defaults.removeObject(forKey: snapshotKey)
    }
}
