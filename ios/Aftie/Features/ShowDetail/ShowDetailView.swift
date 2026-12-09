import AftieCore
import AftieDesign
import SwiftData
import SwiftUI

/// The Show (DESIGN §4.7): one screen that changes shape with the night. Going and countdown show
/// the clock; day-of says tonight; recap asks how it was with a one-tap meter; archive keeps the
/// rating, the line and the setlist. Removing is immediate, with undo on Home (no confirm dialog).
struct ShowDetailView: View {
    @Environment(ShowStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Entry]

    @State private var layer: Layer?
    @State private var setlist: SetlistState = .idle
    @State private var removeTick = 0
    @State private var meterRating: Int?

    enum Layer: Identifiable {
        case details, recap
        var id: Int { self == .details ? 0 : 1 }
    }

    enum SetlistState: Equatable {
        case idle, loading, loaded(SetlistDTO), empty, offline
    }

    init(entryID: UUID) {
        _matches = Query(filter: #Predicate<Entry> { $0.id == entryID })
    }

    var body: some View {
        Group {
            if let entry = matches.first {
                content(entry)
            } else {
                Color.clear.onAppear { dismiss() } // removed (here, or on another device)
            }
        }
        .background(Ink.night.ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
        .haptic(.warning, trigger: removeTick)
    }

    @ViewBuilder
    private func content(_ entry: Entry) -> some View {
        let phase = entry.phase()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Hero(entry: entry, phase: phase, showNumber: store.showNumber(for: entry))

                VStack(alignment: .leading, spacing: 36) {
                    switch phase {
                    case .going, .countdown:
                        countdownPanel(entry)
                    case .dayOf:
                        dayOfPanel(entry)
                    case .recap:
                        recapPanel(entry)
                        setlistPanel(entry)
                        nextUp(entry)
                    case .archive:
                        archivePanel(entry)
                        setlistPanel(entry)
                        nextUp(entry)
                    }
                    actions(entry)
                }
                .padding(20)
                .padding(.top, 8)
            }
        }
        .ignoresSafeArea(edges: .top)
        .scrollIndicators(.hidden)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if entry.event?.isPrivate == true {
                        Button(Copy.Show.menuEdit, systemImage: "square.and.pencil") { layer = .details }
                    }
                    if phase == .recap || phase == .archive {
                        Button(Copy.Show.menuRate) { layer = .recap }
                    }
                    Button(Copy.Show.menuRemove, role: .destructive) { remove(entry) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(Ink.paper)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("show.menu")
            }
        }
        .sheet(item: $layer) { sheet in
            switch sheet {
            case .details:
                NavigationStack { ManualEntryView(editing: entry) { _ in } }
                    .presentationBackground(Ink.night)
                    .presentationCornerRadius(28)
            case .recap:
                RecapSheet(entry: entry)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Ink.night)
                    .presentationCornerRadius(28)
            }
        }
        .task(id: entry.id) {
            meterRating = entry.rating
            await loadSetlist(entry)
        }
        .onChange(of: entry.rating) { _, new in meterRating = new }
    }

    // MARK: - Phase panels

    private func countdownPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker(Copy.phaseKicker(entry.phase()), color: Ink.ember)
            CountdownDigits(start: entry.start, end: entry.end, size: 64)
            Text(Copy.countdownLine(start: entry.start, today: .today()))
                .type(.serifM)
                .foregroundStyle(Ink.paper.opacity(0.85))
            if entry.event?.doorsAt == nil {
                Text(Copy.Show.doorsFootnote)
                    .type(.serifS)
                    .foregroundStyle(Ink.dim)
            }
        }
    }

    private func dayOfPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker(Copy.phaseKicker(.dayOf), color: Ink.ember)
            Text(Copy.countdownLine(start: entry.start, today: .today(), doors: doorsText(entry)))
                .type(.displayM)
                .foregroundStyle(Ink.paper)
            CountdownDigits(start: entry.start, end: entry.end, size: 54)
        }
    }

    /// Recap, unrated: one tap on the meter keeps the rating right here.
    private func recapPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker(Copy.Recap.kicker, color: Ink.ember)
            Text(Copy.Recap.question)
                .type(.serifL)
                .foregroundStyle(Ink.paper)
            RatingMeter(rating: $meterRating, size: .full) { value in
                try? store.rate(entry, value)
            }
            if let label = RatingMeterMath.label(meterRating) {
                Kicker(label, color: Ink.dim)
            }
            if let caption = entry.caption, !caption.isEmpty {
                quote(caption)
            }
            Button { layer = .recap } label: {
                HStack(spacing: 6) {
                    Text(entry.caption == nil ? Copy.Recap.addLine : Copy.Show.menuRate).type(.headlineS)
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                }
                .foregroundStyle(Ink.ember)
                .frame(minHeight: 44)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("show.addLine")
        }
    }

    /// Archive: the meter, the number, the line.
    private func archivePanel(_ entry: Entry) -> some View {
        Button { layer = .recap } label: {
            VStack(alignment: .leading, spacing: 12) {
                Kicker(Copy.Recap.kicker, color: Ink.ember)
                if let rating = entry.rating {
                    HStack(alignment: .lastTextBaseline, spacing: 14) {
                        Text(RatingScale.display(rating)).type(.numeralsXL).foregroundStyle(Ink.paper)
                        MiniRatingMeter(rating: rating).scaleEffect(2, anchor: .bottomLeading).frame(width: 46, height: 28,
                                                                                                    alignment: .bottomLeading)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Rated \(RatingScale.spoken(rating))")
                }
                if let caption = entry.caption, !caption.isEmpty {
                    quote(caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private func quote(_ text: String) -> some View {
        Text("\u{201C}\(text)\u{201D}")
            .font(Typeface.serif(21, italic: true))
            .foregroundStyle(Ink.paper)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func setlistPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Setlist").type(.headlineL).foregroundStyle(Ink.paper).accessibilityAddTraits(.isHeader)
                Spacer()
                if case let .loaded(s) = setlist {
                    Kicker(Copy.Show.songs(s.sets.reduce(0) { $0 + $1.songs.count }), color: Ink.dim)
                }
            }
            Rule()
            switch setlist {
            case .idle, .loading:
                SkeletonLines(widths: [180, 140, 220, 160, 120, 200], label: "Loading the setlist")
            case .empty:
                Text(Copy.Show.noSetlist)
                    .type(.serifM).foregroundStyle(Ink.dim)
            case .offline:
                Text(Copy.Show.offlineSetlist)
                    .type(.serifM).foregroundStyle(Ink.dim)
            case let .loaded(s):
                SetlistBody(setlist: s)
            }
        }
    }

    /// H25, only at the foot of the most recent show: the next show is the cure.
    @ViewBuilder
    private func nextUp(_ entry: Entry) -> some View {
        if let n = store.showNumber(for: entry), n == store.attendedCount() {
            let next = store.nextUpcoming()
            VStack(alignment: .leading, spacing: 10) {
                Rule()
                if let next {
                    Text(Copy.nextUp(artist: next.title, days: ShowDay.today().days(until: next.start)))
                        .type(.serifM)
                        .foregroundStyle(Ink.paper)
                } else {
                    Button { model.deepLink = .add } label: {
                        HStack(spacing: 6) {
                            Text(Copy.nextUp(artist: nil, days: nil)).type(.headlineS)
                            Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                        }
                        .foregroundStyle(Ink.ember)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }

    private func actions(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            if entry.event?.isPrivate == true {
                GhostButton(title: "Edit") { layer = .details }
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    private func doorsText(_ entry: Entry) -> String? {
        guard let doors = entry.event?.doorsAt else { return nil }
        var style = Date.FormatStyle.dateTime.hour().minute()
        if let tz = entry.event?.venue?.timezone.flatMap(TimeZone.init(identifier:)) { style.timeZone = tz }
        return doors.formatted(style)
    }

    // MARK: - Actions

    private func remove(_ entry: Entry) {
        removeTick += 1
        try? store.remove(entry)
        dismiss()
    }

    // MARK: - Data

    private func loadSetlist(_ entry: Entry) async {
        guard entry.status == .attended || entry.phase() == .recap, let event = entry.event else { return }
        if let cached = store.cachedSetlist(eventID: event.id) {
            setlist = cached.isEmpty ? .empty : .loaded(cached)
            return
        }
        guard event.setlistFMID != nil else { setlist = .empty; return }
        setlist = .loading
        do {
            let fetched = try await store.setlist(for: event)
            withAnimation(Motion.collapse) {
                if let fetched, !fetched.isEmpty { setlist = .loaded(fetched) } else { setlist = .empty }
            }
        } catch {
            setlist = error.isOfflineError ? .offline : .empty
        }
    }
}

// MARK: - Hero

private struct Hero: View {
    let entry: Entry
    let phase: ShowPhase
    let showNumber: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geo in
            let pull = max(0, geo.frame(in: .scrollView).minY)
            ZStack(alignment: .bottomLeading) {
                PosterArt(seed: entry.title)
                LinearGradient(colors: [.clear, Ink.night.opacity(0.4), Ink.night], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Kicker(kicker, color: Ink.ember)
                        Text("·").foregroundStyle(Ink.faint)
                        Kicker(Copy.phaseKicker(phase), color: Ink.paper.opacity(0.8))
                    }
                    Text(entry.title.uppercased())
                        .type(.displayXL)
                        .foregroundStyle(Ink.paper)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("show.title")
                        .minimumScaleFactor(0.4)
                    if let venue = entry.event?.venue {
                        Text(venue.name)
                            .type(.headlineM)
                            .foregroundStyle(Ink.paper)
                        if let place = venue.place {
                            Text(place).font(.subheadline).foregroundStyle(Ink.dim)
                        }
                    }
                    Text(dateLine)
                        .font(Typeface.serif(17, italic: true))
                        .foregroundStyle(Ink.dim)
                }
                .padding(20)
            }
            .frame(width: geo.size.width, height: geo.size.height + pull)
            .offset(y: -pull) // stretchy header
        }
        .frame(height: 480)
    }

    private var dateLine: String {
        if let end = entry.end, end != entry.start { return "\(entry.start.shortText) – \(end.shortText)" }
        return entry.start.longText
    }

    /// "Show #48" once it happened; "Festival" or "Live" before.
    private var kicker: String {
        if let showNumber { return "Show #\(showNumber)" }
        return entry.event?.type == .festival ? "Festival" : "Live"
    }
}

private struct SetlistBody: View {
    let setlist: SetlistDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            let numbered = numberedSongs()
            ForEach(Array(setlist.sets.enumerated()), id: \.offset) { idx, set in
                VStack(alignment: .leading, spacing: 10) {
                    if set.encore || set.name != nil || setlist.sets.count > 1 {
                        Kicker(set.encore ? (set.name ?? "Encore") : (set.name ?? "Set \(idx + 1)"),
                               color: set.encore ? Ink.ember : Ink.dim)
                    }
                    ForEach(numbered[idx]) { item in
                        let song = item.song
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(String(format: "%02d", item.number))
                                .type(.numeralsS)
                                .foregroundStyle(Ink.dim)
                                .frame(minWidth: 26, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).type(.headlineM).foregroundStyle(Ink.paper)
                                if let note = song.cover.map({ "\($0) cover" }) ?? song.info {
                                    Text(note).type(.serifS).foregroundStyle(Ink.dim)
                                }
                            }
                        }
                    }
                }
            }
            if let url = setlist.url.flatMap(URL.init(string:)) {
                Link(destination: url) {
                    Kicker("Setlist via setlist.fm ↗", color: Ink.dim, size: 10)
                }
            }
        }
    }

    struct NumberedSong: Identifiable {
        let number: Int
        let song: SetlistDTO.Song
        var id: Int { number }
    }

    /// Song numbers run continuously across sets.
    private func numberedSongs() -> [[NumberedSong]] {
        var n = 0
        return setlist.sets.map { set in
            set.songs.map { song in
                n += 1
                return NumberedSong(number: n, song: song)
            }
        }
    }
}
