import Foundation

/// Groups an already-sorted list into consecutive year sections in one pass (no dictionary,
/// no re-sort), keeping each item's position in the whole list so stubs can be numbered.
public struct YearSection<Item>: Identifiable {
    public struct Numbered {
        /// Position in the full list.
        public let index: Int
        public let item: Item
    }

    public let year: String
    public let items: [Numbered]
    public var id: String { year }
}

public enum YearSections {
    public static func make<Item>(_ items: [Item], year: (Item) -> String) -> [YearSection<Item>] {
        var sections: [YearSection<Item>] = []
        var current: [YearSection<Item>.Numbered] = []
        var currentYear: String?
        for (i, item) in items.enumerated() {
            let y = year(item)
            if y != currentYear, let cy = currentYear {
                sections.append(YearSection(year: cy, items: current))
                current = []
            }
            currentYear = y
            current.append(YearSection<Item>.Numbered(index: i, item: item))
        }
        if let cy = currentYear { sections.append(YearSection(year: cy, items: current)) }
        return sections
    }
}
