import AftieCore
import AftieDesign
import SwiftUI
import WidgetKit

@main
struct AftieWidgetBundle: WidgetBundle {
    var body: some Widget {
        CountdownWidget()
        // Stage 2: CountdownLiveActivity() — reuses NextShow + CountdownDisplay from Shared/.
    }
}

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedStore.widgetKind, provider: CountdownProvider()) { entry in
            CountdownWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground(show: entry.show) }
        }
        .configurationDisplayName("Next show")
        .description("Count down to your next show.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - Timeline

struct CountdownEntry: TimelineEntry {
    let date: Date
    let show: WidgetSnapshot.NextShow?
    let attendedCount: Int
}

struct CountdownProvider: TimelineProvider {
    static let sample = WidgetSnapshot.NextShow(
        id: UUID(), title: "Fontaines D.C.", venue: "Brixton Academy", city: "London",
        startsOn: ShowDay.today().adding(days: 12), endsOn: nil
    )

    func placeholder(in context: Context) -> CountdownEntry {
        CountdownEntry(date: .now, show: Self.sample, attendedCount: 42)
    }

    func getSnapshot(in context: Context, completion: @escaping (CountdownEntry) -> Void) {
        let snap = SharedStore.readSnapshot()
        let show = snap.featured(at: .now) ?? (context.isPreview ? Self.sample : nil)
        completion(CountdownEntry(date: .now, show: show, attendedCount: snap.attendedCount))
    }

    /// Hourly entries for the next 48h (days/hours precision), plus exact entries at midnight and
    /// at doors so "TONIGHT" and roll-over to the next show happen on time without the app.
    /// The app also calls reloadTimelines after every change, so a newly added show appears immediately.
    func getTimeline(in context: Context, completion: @escaping (Timeline<CountdownEntry>) -> Void) {
        let snap = SharedStore.readSnapshot()
        let cal = Calendar.current
        let now = Date.now
        let topOfHour = cal.dateInterval(of: .hour, for: now)?.start ?? now

        var dates: Set<Date> = [now]
        for h in 1...48 { dates.insert(topOfHour.addingTimeInterval(Double(h) * 3600)) }
        for show in snap.upcoming {
            dates.insert(show.startsOn.date(calendar: cal))
            dates.insert(ShowLifecycle.doors(on: show.startsOn, calendar: cal))
            dates.insert((show.endsOn ?? show.startsOn).adding(days: 1, calendar: cal).date(calendar: cal))
        }
        let horizon = now.addingTimeInterval(48 * 3600)
        let entries = dates.filter { $0 >= now && $0 <= horizon }.sorted().map {
            CountdownEntry(date: $0, show: snap.featured(at: $0, calendar: cal), attendedCount: snap.attendedCount)
        }
        completion(Timeline(entries: entries, policy: .after(horizon)))
    }
}

// MARK: - Views

struct CountdownWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CountdownEntry

    var body: some View {
        Group {
            if let show = entry.show {
                switch family {
                case .systemMedium: medium(show)
                default: small(show)
                }
            } else {
                empty
            }
        }
        .foregroundStyle(Ink.paper)
        .widgetURL(entry.show.map { URL(string: "aftie://show/\($0.id.uuidString)")! } ?? URL(string: "aftie://add")!)
    }

    private func display(_ show: WidgetSnapshot.NextShow) -> CountdownDisplay {
        CountdownDisplay.make(start: show.startsOn, end: show.endsOn, now: entry.date)
    }

    private func small(_ show: WidgetSnapshot.NextShow) -> some View {
        let d = display(show)
        return VStack(alignment: .leading, spacing: 0) {
            kicker("Next up")
            Spacer(minLength: 0)
            numeral(d, size: 58)
            Text(show.title)
                .font(Typeface.headline(17))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.top, 4)
            if let venue = show.venue {
                Text(venue)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Ink.paper.opacity(0.7))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
    }

    private func medium(_ show: WidgetSnapshot.NextShow) -> some View {
        let d = display(show)
        return HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                kicker("Next up")
                Spacer(minLength: 0)
                numeral(d, size: 72)
                Text(d.detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Ink.paper.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxHeight: .infinity, alignment: .leading)

            Rectangle().fill(Ink.paper.opacity(0.18)).frame(width: 1).padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 3) {
                Spacer(minLength: 0)
                Text(show.startsOn.date(hour: 12).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()).uppercased())
                    .font(Typeface.kicker(10))
                    .tracking(1.6)
                    .foregroundStyle(Ink.ember)
                Text(show.title.uppercased())
                    .font(Typeface.display(30))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                if let venue = show.venue {
                    Text(venue).font(Typeface.headline(15)).lineLimit(1)
                }
                if let city = show.city {
                    Text(city).font(.system(size: 12)).foregroundStyle(Ink.paper.opacity(0.7)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(16)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            kicker("Aftie")
            Spacer(minLength: 0)
            Text("THE LIGHTS ARE DOWN.")
                .font(Typeface.display(family == .systemMedium ? 34 : 26))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text("Tap to add your next show.")
                .font(Typeface.serif(13, italic: true))
                .foregroundStyle(Ink.paper.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
    }

    private func kicker(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Typeface.kicker(10))
            .tracking(2)
            .foregroundStyle(Ink.paper.opacity(0.75))
    }

    private func numeral(_ d: CountdownDisplay, size: CGFloat) -> some View {
        let h = d.headline
        return HStack(alignment: .lastTextBaseline, spacing: 4) {
            Text(h.value)
                .font(Typeface.numerals(size))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .contentTransition(.numericText(countsDown: true))
            if !h.unit.isEmpty {
                Text(h.unit)
                    .font(Typeface.kicker(11))
                    .tracking(1.5)
                    .foregroundStyle(Ink.ember)
            }
        }
    }
}

private struct WidgetBackground: View {
    let show: WidgetSnapshot.NextShow?

    var body: some View {
        ZStack {
            if let show {
                Poster(seed: show.title).background
            } else {
                Ink.night
                RadialGradient(colors: [Ink.ember.opacity(0.5), .clear], center: .topLeading, startRadius: 0, endRadius: 220)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
        }
    }
}

#Preview(as: .systemSmall) {
    CountdownWidget()
} timeline: {
    CountdownEntry(date: .now, show: CountdownProvider.sample, attendedCount: 42)
    CountdownEntry(date: .now, show: nil, attendedCount: 0)
}

#Preview(as: .systemMedium) {
    CountdownWidget()
} timeline: {
    CountdownEntry(date: .now, show: CountdownProvider.sample, attendedCount: 42)
}
