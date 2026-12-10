import AftieCore
import AftieDesign
import AftieIngest
import SwiftData
import SwiftUI
import UIKit

/// Home (DESIGN §4.3): one scrolling issue, ordered by time. Masthead with the show count, the next
/// show with a live countdown, the rest of what's coming up, last week's shows still waiting for a
/// rating, then the archive as ticket stubs by year, and the colophon with settings at the foot.
/// Everything else is a layer (Add, Settings, Recap) that slides over and goes away.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ShowStore.self) private var store

    @Query(filter: #Predicate<Entry> { $0.statusRaw == "going" }, sort: \Entry.startsOn)
    private var going: [Entry]

    @Query(filter: #Predicate<Entry> { $0.statusRaw == "attended" }, sort: \Entry.startsOn, order: .reverse)
    private var attended: [Entry]

    @State private var layer: Layer?
    @State private var path = NavigationPath()
    @State private var pullArmed = false
    /// Where the top of the content sits at rest (it depends on safe-area insets).
    @State private var pullRest: CGFloat?
    @State private var pullTick = 0
    /// Ratings just kept on a Still ringing card: the card says "Kept." for a beat, then leaves.
    @State private var justKept: [UUID: Int] = [:]
    @State private var stamp: AddShowView.Stamp?
    @State private var stampTick = 0
    /// Find my shows, as a full-screen layer.
    @State private var scanCover: FindMyShowsFlow.Mode?
    /// "Got more?" was tapped with photos and calendar both off: say so, ask nothing.
    @State private var scanBlocked = false

    enum Layer: String, Identifiable {
        case add, settings
        var id: String { rawValue }
    }

    struct ManualRoute: Hashable { let prefill: String }

    /// Promotion runs on launch/foreground, but don't show a stale "up next" in between.
    private var upcoming: [Entry] {
        let today = ShowDay.today().iso
        return going.filter { ($0.endsOn ?? $0.startsOn) >= today }
    }

    private var isBrandNew: Bool { going.isEmpty && attended.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    pullSensor
                    Masthead(count: attended.count, syncing: store.sync.pendingCount > 0, offline: !model.connectivity.isOnline)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)

                    if isBrandNew {
                        FirstNightView(store: store, onAdded: celebrateInline, onOpen: openShow,
                                       onByHand: { path.append(ManualRoute(prefill: $0)) })
                            .padding(.top, 20)
                        GotMoreRow(blocked: scanBlocked, onScan: rescan, onSearch: nil)
                            .padding(.horizontal, 20)
                            .padding(.top, 28)
                    } else {
                        upNext.padding(.top, 24)
                        moreUpcoming
                        stillRinging
                        archive.padding(.top, 40)
                        if attended.count < 10 {
                            GotMoreRow(blocked: scanBlocked, onScan: rescan, onSearch: { layer = .add })
                                .padding(.horizontal, 20)
                                .padding(.top, 32)
                        }
                        colophon.padding(.top, 48)
                    }
                }
                .padding(.bottom, 140)
            }
            .coordinateSpace(name: "home")
            .scrollIndicators(.hidden)
            .background(Ink.night.ignoresSafeArea())
            .overlay(alignment: .bottom) { bottomBar }
            .navigationDestination(for: UUID.self) { id in
                ShowDetailView(entryID: id)
            }
            .navigationDestination(for: ManualRoute.self) { route in
                ManualEntryView(prefill: route.prefill, status: .going) { _ in
                    if !path.isEmpty { path.removeLast() }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $layer) { which in
            switch which {
            case .add:
                AddShowView(store: store) { id in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openShow(id) }
                }
                .presentationDetents([.large])
                .presentationBackground(Ink.night)
                .presentationCornerRadius(28)
            case .settings:
                SettingsView()
                    .presentationDetents([.large])
                    .presentationBackground(Ink.night)
                    .presentationCornerRadius(28)
            }
        }
        .fullScreenCover(item: $scanCover) { mode in
            FindMyShowsFlow(mode: mode, store: store, env: model.scan, backend: model.backend) { kept, search in
                scanCover = nil
                if search && kept == 0 && !isBrandNew {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { layer = .add }
                }
            }
        }
        .overlay {
            if let stamp {
                StampOverlay(title: stamp.title, line: stamp.line).transition(Motion.stampTransition)
            }
        }
        .haptic(.success, trigger: stampTick)
        .haptic(.secondary, trigger: pullTick)
        .onAppear {
            model.markInteractive()
            offerFindMyShows()
        }
        .onChange(of: store.sync.lastSyncedAt) { _, _ in offerFindMyShows() }
        .onChange(of: model.deepLink) { _, link in
            guard let link else { return }
            model.deepLink = nil
            switch link {
            case .add:
                layer = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { layer = .add }
            case let .show(id): openShow(id)
            case .scan:
                layer = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { rescan() }
            }
        }
        .motion(Motion.settle, value: going.map(\.id))
        .motion(Motion.settle, value: attended.map(\.id))
    }

    /// A brand-new archive is offered Find my shows once (DESIGN §2), after the first sync has had its
    /// say: a returning user on a new phone sees their shows arrive, not an onboarding cover.
    private func offerFindMyShows() {
        guard isBrandNew, scanCover == nil, layer == nil, !model.findMyShowsOffered, store.sync.lastSyncedAt != nil else { return }
        model.findMyShowsOffered = true
        scanCover = .onboarding
    }

    /// "Scan photos and calendar again". A permission that was declined is never asked for again: with
    /// both off, the row says so and points at Settings instead.
    private func rescan() {
        if model.scan.photos.access() == .denied && model.scan.calendar.access() == .denied {
            withAnimation(.smooth) { scanBlocked = true }
            return
        }
        scanCover = .rescan
    }

    private func openShow(_ id: UUID) {
        path = NavigationPath()
        path.append(id)
    }

    // MARK: - Pull down to add (replaces pull-to-refresh: sync already runs on every change)

    private var pullSensor: some View {
        GeometryReader { geo in
            Color.clear.preference(key: PullOffsetKey.self, value: geo.frame(in: .named("home")).minY)
        }
        .frame(height: 0)
        .onPreferenceChange(PullOffsetKey.self) { raw in
            guard let rest = pullRest else {
                pullRest = raw
                return
            }
            let y = raw - rest
            if y > 90, !pullArmed, layer == nil, !isBrandNew {
                pullArmed = true
                pullTick += 1
                layer = .add
            } else if y < 10 {
                pullArmed = false
            }
        }
    }

    // MARK: - Up next

    @ViewBuilder
    private var upNext: some View {
        SectionHeader(title: "Up next", count: upcoming.count)
            .padding(.horizontal, 20)

        if let hero = upcoming.first {
            NavigationLink(value: hero.id) {
                UpNextHero(entry: hero)
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            .accessibilityIdentifier("home.upNext")
            .padding(.horizontal, 16)
            .padding(.top, 14)
        } else {
            EmptyCard(kicker: Copy.UpNextEmpty.kicker, title: Copy.UpNextEmpty.title, message: Copy.UpNextEmpty.body,
                      cta: Copy.UpNextEmpty.cta) { layer = .add }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .accessibilityIdentifier("home.upNextEmpty")
        }
    }

    @ViewBuilder
    private var moreUpcoming: some View {
        if upcoming.count > 1 {
            VStack(spacing: 10) {
                ForEach(upcoming.dropFirst()) { entry in
                    NavigationLink(value: entry.id) {
                        StubRow(title: entry.title, place: entry.placeLine, day: entry.start, style: .upcoming)
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                    .accessibilityIdentifier("upcoming.stub")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }

    // MARK: - Still ringing (rate in one tap)

    private var ringing: [Entry] {
        HomeSections.stillRinging(attended, keeping: Set(justKept.keys))
    }

    @ViewBuilder
    private var stillRinging: some View {
        let cards = ringing
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(Copy.StillRinging.title)
                    .type(.headlineL)
                    .foregroundStyle(Ink.paper)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(cards) { entry in
                            RingingCard(entry: entry, kept: justKept[entry.id]) { rating in keep(entry, rating) }
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.top, 36)
        }
    }

    private func keep(_ entry: Entry, _ rating: Int?) {
        guard let rating else { return }
        try? store.rate(entry, rating)
        justKept[entry.id] = store.showNumber(for: entry) ?? attended.count
        stampTick += 1
        let id = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation(Motion.collapse) { _ = justKept.removeValue(forKey: id) }
        }
    }

    // MARK: - Archive: a wall of stubs by year

    @ViewBuilder
    private var archive: some View {
        SectionHeader(title: "Your archive", count: attended.count)
            .padding(.horizontal, 20)

        if attended.isEmpty {
            EmptyCard(kicker: "Your archive starts here", title: Copy.FirstNight.title, message: Copy.FirstNight.body,
                      cta: "Log a past show") { layer = .add }
                .padding(.horizontal, 16)
                .padding(.top, 14)
        } else {
            let total = attended.count
            ForEach(YearSections.make(attended) { String($0.startsOn.prefix(4)) }) { section in
                Section {
                    VStack(spacing: 10) {
                        ForEach(section.items, id: \.item.id) { numbered in
                            let entry = numbered.item
                            NavigationLink(value: entry.id) {
                                StubRow(title: entry.title, place: entry.placeLine, day: entry.start,
                                        style: .attended(number: total - numbered.index), rating: entry.rating,
                                        earned: entry.event?.type == .festival ? "Festival" : nil)
                            }
                            .buttonStyle(PressableStyle(scale: 0.98))
                            .accessibilityIdentifier("archive.stub")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                } header: {
                    YearHeader(year: section.year, count: section.items.count)
                }
            }
        }
    }

    // MARK: - Colophon

    private var colophon: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rule()
            Text(Copy.Colophon.line)
                .type(.serifM)
                .foregroundStyle(Ink.dim)
            Button { layer = .settings } label: {
                Text(Copy.Colophon.settings)
                    .type(.headlineS)
                    .foregroundStyle(Ink.paper)
                    .frame(minHeight: 44)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("home.settings")
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Floating: undo toast above the Add button

    private var bottomBar: some View {
        VStack(spacing: 12) {
            if let removal = store.lastRemoval {
                UndoToast(message: Copy.Show.undo, actionTitle: Copy.Show.undoAction) {
                    withAnimation(Motion.settle) { try? store.undoRemoval() }
                }
                .id(removal.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !isBrandNew {
                EmberButton(title: "Add a show", systemImage: "plus") { layer = .add }
                    .accessibilityIdentifier("home.add")
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, 12)
        .motion(Motion.settle, value: store.lastRemoval)
    }

    // MARK: - First night: search inline on Home

    private func celebrateInline(_ entry: Entry) {
        stampTick += 1
        withAnimation(Motion.stamp) {
            stamp = AddShowView.Stamp(title: entry.title, line: StampOverlay.line(for: entry, store: store))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.stampHold) {
            withAnimation(Motion.settle) { stamp = nil }
        }
    }
}

/// Pure section logic for Home, tested in `HomeSectionsTests`.
enum HomeSections {
    /// Shows attended in the last 7 days with no rating yet (DESIGN §4.3.5). They leave on their own
    /// after a week, with no trace and no guilt. `keeping` holds cards just rated, for their "Kept." beat.
    static func stillRinging(_ attended: [Entry], keeping: Set<UUID> = [], today: ShowDay = .today()) -> [Entry] {
        let window = today.dayNumber - 7
        return attended.filter { e in
            let last = (e.end ?? e.start).dayNumber
            return last >= window && last < today.dayNumber && (e.rating == nil || keeping.contains(e.id))
        }
    }
}

private struct PullOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Pieces

private struct Masthead: View {
    let count: Int
    let syncing: Bool
    let offline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Kicker(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                Spacer()
                if offline || syncing {
                    HStack(spacing: 6) {
                        Circle().fill(offline ? Ink.faint : Ink.ember).frame(width: 6, height: 6)
                        Kicker(offline ? "Offline · saved" : "Syncing", color: Ink.dim, size: 10)
                    }
                    .transition(.opacity)
                }
            }
            HStack(alignment: .lastTextBaseline) {
                Text("AFTIE")
                    .type(.displayL)
                    .foregroundStyle(Ink.paper)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.masthead")
                Spacer()
                Text(Copy.masthead(count: count))
                    .font(Typeface.serif(20, italic: true))
                    .foregroundStyle(Ink.dim)
                    .contentTransition(.numericText())
                    .accessibilityLabel(count == 1 ? "1 show" : "\(count) shows")
                    .accessibilityIdentifier("home.count")
            }
            Rule()
        }
        .animation(.smooth, value: offline)
        .animation(.smooth, value: syncing)
        .animation(Motion.roll, value: count)
    }
}

private struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .type(.headlineL)
                .foregroundStyle(Ink.paper)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .type(.numeralsS)
                    .foregroundStyle(Ink.dim)
                    .contentTransition(.numericText())
            }
        }
    }
}

/// A pinned year header over the stubs: the year large and ghosted, the count as a kicker.
private struct YearHeader: View {
    let year: String
    let count: Int

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(year)
                .type(.displayL)
                .foregroundStyle(Ink.paper.opacity(0.16))
            Spacer()
            Kicker(Copy.showCount(count), color: Ink.dim)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.night.opacity(0.96))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("archive.year.\(year)")
    }
}

/// The nearest show, wearing its poster, with a live countdown and one line by distance (H6–H10).
struct UpNextHero: View {
    let entry: Entry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PosterArt(seed: entry.title)
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Kicker(Copy.phaseKicker(entry.phase()), color: Ink.paper.opacity(0.85))
                    Spacer()
                    Kicker(entry.start.shortText, color: Ink.paper.opacity(0.85))
                }
                Spacer(minLength: 40)
                Text(entry.title.uppercased())
                    .type(.displayL)
                    .foregroundStyle(Ink.paper)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                if let place = entry.placeLine {
                    Text(place)
                        .type(.serifM)
                        .foregroundStyle(Ink.paper.opacity(0.85))
                        .lineLimit(1)
                }
                Rule().opacity(0.7).padding(.vertical, 4)
                CountdownDigits(start: entry.start, end: entry.end, size: 44)
                Text(Copy.countdownLine(start: entry.start, today: .today()))
                    .type(.serifS)
                    .foregroundStyle(Ink.paper.opacity(0.85))
            }
            .padding(20)
        }
        .frame(minHeight: 440, maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : 440)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

/// "Still ringing": poster band, the show, "How was it?" and a compact meter. One tap keeps it.
private struct RingingCard: View {
    let entry: Entry
    let kept: Int?
    let onRate: (Int?) -> Void
    @State private var rating: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PosterArt(seed: entry.title, showGlyph: false)
                .frame(height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(entry.title)
                .type(.headlineM)
                .foregroundStyle(Ink.paper)
                .lineLimit(1)
            if let kept {
                Text(Copy.StillRinging.kept(kept))
                    .type(.serifM)
                    .foregroundStyle(Ink.ember)
                    .transition(.opacity)
            } else {
                Text(Copy.StillRinging.question)
                    .type(.serifS)
                    .foregroundStyle(Ink.dim)
                RatingMeter(rating: $rating, size: .compact, onCommit: onRate)
            }
        }
        .padding(16)
        .frame(width: 280, height: 200, alignment: .topLeading)
        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ringing.card")
    }
}

/// "Got more?" (DESIGN §1, H-rows): while the archive is small, one quiet row brings in more shows.
struct GotMoreRow: View {
    let blocked: Bool
    let onScan: () -> Void
    /// nil on the first-night Home, where the search field is already on screen.
    let onSearch: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rule().padding(.bottom, 8)
            Text(Copy.GotMore.title)
                .type(.headlineM)
                .foregroundStyle(Ink.paper)
                .accessibilityAddTraits(.isHeader)
            if blocked {
                NoteRow(text: Copy.GotMore.photosOff, action: Copy.Reveal.openSettings) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .accessibilityIdentifier("home.gotMore.blocked")
            } else {
                link(Copy.GotMore.scan, id: "home.gotMore.scan", action: onScan)
            }
            if let onSearch {
                link(Copy.GotMore.search, id: "home.gotMore.search", action: onSearch)
            }
        }
    }

    private func link(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).type(.headlineS)
                Image(systemName: "arrow.right").font(.system(size: 12, weight: .black))
            }
            .foregroundStyle(Ink.ember)
            .frame(minHeight: 44)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(id)
    }
}
