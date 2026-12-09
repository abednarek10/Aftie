import AftieCore
import Foundation
import SwiftData
import WidgetKit

/// Publishes the next-shows snapshot to the App Group and reloads the widget.
/// Called after every local change and every sync merge, so adding an upcoming show
/// reaches the widget immediately (reloadTimelines is not budgeted while the app is foreground).
@MainActor
final class WidgetBridge {
    private var lastPublished: WidgetSnapshot?

    func publish(from context: ModelContext, now: Date = .now) {
        LaunchClock.shared.noteWork("widget.publish")
        let todayISO = ShowDay.today(now).iso
        var d = FetchDescriptor<Entry>(
            predicate: #Predicate { $0.statusRaw == "going" },
            sortBy: [SortDescriptor(\.startsOn)]
        )
        d.fetchLimit = 12
        let going = ((try? context.fetch(d)) ?? []).filter { ($0.endsOn ?? $0.startsOn) >= todayISO }
        let attended = (try? context.fetchCount(FetchDescriptor<Entry>(predicate: #Predicate { $0.statusRaw == "attended" }))) ?? 0

        let upcoming = going.prefix(5).map { e in
            WidgetSnapshot.NextShow(
                id: e.id,
                title: e.title,
                venue: e.event?.venue?.name,
                city: e.event?.venue?.city,
                startsOn: e.start,
                endsOn: e.end
            )
        }
        let snapshot = WidgetSnapshot(upcoming: Array(upcoming), attendedCount: attended, generatedAt: now)

        // Skip redundant reloads (generatedAt aside).
        if let last = lastPublished, last.upcoming == snapshot.upcoming, last.attendedCount == snapshot.attendedCount { return }
        lastPublished = snapshot
        SharedStore.write(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.widgetKind)
    }

    func clear() {
        lastPublished = nil
        SharedStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.widgetKind)
    }

    /// Detect newly installed widgets (there's no install callback) by diffing the installed
    /// configurations against what we saw last time. Emits one event per new widget.
    func detectNewWidgets(track: @escaping (_ family: String) -> Void) {
        WidgetCenter.shared.getCurrentConfigurations { result in
            guard case let .success(infos) = result else { return }
            let counts = Dictionary(grouping: infos.filter { $0.kind == SharedStore.widgetKind }, by: { Self.name($0.family) })
                .mapValues(\.count)
            Task { @MainActor in
                let key = "widget.knownCounts.v1"
                let known = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
                for (family, count) in counts where count > (known[family] ?? 0) {
                    for _ in 0..<(count - (known[family] ?? 0)) { track(family) }
                }
                UserDefaults.standard.set(counts, forKey: key)
            }
        }
    }

    private nonisolated static func name(_ family: WidgetFamily) -> String {
        switch family {
        case .systemSmall: "small"
        case .systemMedium: "medium"
        case .systemLarge: "large"
        default: "other"
        }
    }
}
