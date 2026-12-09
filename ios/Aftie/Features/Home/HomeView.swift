import AftieCore
import AftieDesign
import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ShowStore.self) private var store

    @Query(filter: #Predicate<Entry> { $0.statusRaw == "going" }, sort: \Entry.startsOn)
    private var going: [Entry]

    @Query(filter: #Predicate<Entry> { $0.statusRaw == "attended" }, sort: \Entry.startsOn, order: .reverse)
    private var attended: [Entry]

    @State private var addMode: AddMode?
    @State private var path: [UUID] = []
    @AppStorage("onboarding.autoPresentedAdd") private var autoPresentedAdd = false

    /// Promotion runs on launch/foreground, but don't show a stale "up next" in between.
    private var upcoming: [Entry] {
        let today = ShowDay.today().iso
        return going.filter { ($0.endsOn ?? $0.startsOn) >= today }
    }

    private var isBrandNew: Bool { going.isEmpty && attended.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Masthead(showCount: going.count + attended.count, pending: store.sync.pendingCount,
                             offline: !model.connectivity.isOnline)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)

                    if isBrandNew {
                        FirstShowEmptyState(onAdd: { addMode = $0 })
                            .padding(.top, 28)
                    } else {
                        upNext
                            .padding(.top, 24)
                        archive
                            .padding(.top, 44)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .background(Ink.night.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if !isBrandNew {
                    EmberButton(title: "Add a show", systemImage: "plus") { addMode = .going }
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .refreshable { await store.sync.sync() }
            .navigationDestination(for: UUID.self) { id in
                ShowDetailView(entryID: id)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $addMode) { mode in
            // After adding we stay on Home and let the new show animate into place.
            AddShowView(initialStatus: mode.status)
            .presentationBackground(Ink.night)
            .presentationCornerRadius(28)
        }
        .onAppear {
            model.markInteractive()
            autoPresentAddIfBrandNew()
        }
        .onChange(of: store.sync.lastSyncedAt) { _, _ in autoPresentAddIfBrandNew() }
        .onChange(of: model.deepLink) { _, link in
            guard let link else { return }
            model.deepLink = nil
            switch link {
            case .add: addMode = .going
            case let .show(id): path = [id]
            }
        }
        .motion(Motion.settle, value: going.map(\.id))
        .motion(Motion.settle, value: attended.map(\.id))
    }

    /// Brand-new user: one line of copy on the sign-in screen, then straight into adding.
    /// Waits for the first sync so a returning user on a fresh install isn't ambushed.
    private func autoPresentAddIfBrandNew() {
        guard !autoPresentedAdd, store.sync.lastSyncedAt != nil else { return }
        autoPresentedAdd = true
        guard isBrandNew else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { addMode = .going }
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

            VStack(spacing: 0) {
                ForEach(upcoming.dropFirst()) { entry in
                    NavigationLink(value: entry.id) { ShowRow(entry: entry) }
                        .buttonStyle(PressableStyle(scale: 0.98))
                    Rule().padding(.leading, 84)
                }
            }
            .padding(.top, 8)
        } else {
            EmptyCard(
                kicker: "Nothing on the calendar",
                title: "THE SILENCE AFTER THE ENCORE.",
                message: "You know the feeling. Find the next one and start the countdown.",
                cta: "Add your next show"
            ) { addMode = .going }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
    }

    // MARK: - Archive

    @ViewBuilder
    private var archive: some View {
        SectionHeader(title: "Your archive", count: attended.count)
            .padding(.horizontal, 20)

        if attended.isEmpty {
            EmptyCard(
                kicker: "Your archive starts here",
                title: "EVERY SHOW BELONGS HERE.",
                message: "Start with the one you still talk about.",
                cta: "Log a past show"
            ) { addMode = .attended }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        } else {
            // One pass over the already-sorted archive; each attended show is a numbered stub.
            let total = attended.count
            ForEach(YearSections.make(attended) { String($0.startsOn.prefix(4)) }) { section in
                HStack(alignment: .lastTextBaseline) {
                    Text(section.year)
                        .type(.displayL)
                        .foregroundStyle(Ink.paper.opacity(0.16))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Kicker("\(section.items.count) show\(section.items.count == 1 ? "" : "s")", color: Ink.dim)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                VStack(spacing: 10) {
                    ForEach(section.items, id: \.item.id) { numbered in
                        let entry = numbered.item
                        NavigationLink(value: entry.id) {
                            StubRow(
                                title: entry.title,
                                place: entry.placeLine,
                                day: entry.start,
                                style: .attended(number: total - numbered.index),
                                rating: entry.rating,
                                earned: entry.event?.type == .festival ? "Festival" : nil
                            )
                        }
                        .buttonStyle(PressableStyle(scale: 0.98))
                        .accessibilityIdentifier("archive.stub")
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

enum AddMode: String, Identifiable {
    case going, attended
    var id: String { rawValue }
    var status: EntryStatus { self == .going ? .going : .attended }
}

// MARK: - Pieces

private struct Masthead: View {
    let showCount: Int
    let pending: Int
    let offline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Kicker(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                Spacer()
                if offline || pending > 0 {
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
                Text("No. \(showCount)")
                    .font(Typeface.serif(20, italic: true))
                    .foregroundStyle(Ink.dim)
                    .contentTransition(.numericText())
            }
            Rule()
        }
        .animation(.smooth, value: offline)
        .animation(.smooth, value: pending)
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
                    .font(Typeface.numerals(16))
                    .foregroundStyle(Ink.dim)
                    .contentTransition(.numericText())
            }
        }
    }
}

/// The nearest show, wearing its poster, with a live countdown.
struct UpNextHero: View {
    let entry: Entry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PosterArt(seed: entry.title)
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Kicker(entry.event?.type == .festival ? "Festival" : "Live", color: Ink.paper.opacity(0.85))
                    Spacer()
                    Kicker(entry.start.shortText, color: Ink.paper.opacity(0.85))
                }
                Spacer(minLength: 40)
                Text(entry.title.uppercased())
                    .type(.displayL)
                    .foregroundStyle(Ink.paper)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.45)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                if let venue = entry.event?.venue {
                    Text([venue.name, venue.city].compactMap { $0 }.joined(separator: " · "))
                        .font(Typeface.serif(17, italic: true))
                        .foregroundStyle(Ink.paper.opacity(0.85))
                        .lineLimit(1)
                }
                Rule().opacity(0.7).padding(.vertical, 4)
                CountdownDigits(start: entry.start, end: entry.end, size: 44)
            }
            .padding(20)
        }
        .frame(minHeight: 440, maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : 440)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct ShowRow: View {
    let entry: Entry

    var body: some View {
        HStack(spacing: 14) {
            DateBlock(day: entry.start)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .type(.headlineM)
                    .foregroundStyle(Ink.paper)
                    .lineLimit(1)
                if let venue = entry.event?.venue {
                    Text([venue.name, venue.city].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(Ink.dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var trailing: some View {
        if entry.status == .going {
            let days = ShowDay.today().days(until: entry.start)
            Text(days <= 0 ? "TODAY" : "\(days)D")
                .font(Typeface.numerals(15))
                .foregroundStyle(days <= 7 ? Ink.ember : Ink.dim)
        } else if let rating = entry.rating {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(rating)").font(Typeface.numerals(20)).foregroundStyle(Ink.paper)
                Text("/10").font(.caption2.weight(.semibold)).foregroundStyle(Ink.dim)
            }
        } else {
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Ink.faint)
        }
    }
}
