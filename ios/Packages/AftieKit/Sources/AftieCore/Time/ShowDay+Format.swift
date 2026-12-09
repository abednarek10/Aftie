import Foundation

public extension ShowDay {
    /// "Friday, March 14, 2026" in the user's locale.
    var longText: String { date(hour: 12).formatted(.dateTime.weekday(.wide).month(.wide).day().year()) }
    /// "Mar 14, 2026" in the user's locale.
    var shortText: String { date(hour: 12).formatted(.dateTime.month(.abbreviated).day().year()) }
}
