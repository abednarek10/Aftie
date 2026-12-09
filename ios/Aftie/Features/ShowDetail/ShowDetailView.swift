import AftieCore
import AftieDesign
import SwiftData
import SwiftUI

struct ShowDetailView: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Entry]

    @State private var editing: EditSheet?
    @State private var confirmDelete = false
    @State private var setlist: SetlistState = .idle
    @State private var deleteTick = 0

    enum EditSheet: Identifiable {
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
                Color.clear.onAppear { dismiss() } // deleted (here or on another device)
            }
        }
        .background(Ink.night.ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
        .sensoryFeedback(.warning, trigger: deleteTick)
    }

    @ViewBuilder
    private func content(_ entry: Entry) -> some View {
        let phase = entry.phase()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Hero(entry: entry, phase: phase)

                VStack(alignment: .leading, spacing: 36) {
                    switch phase {
                    case .going, .countdown, .dayOf:
                        countdownPanel(entry)
                    case .recap, .archive:
                        recapPanel(entry)
                        setlistPanel(entry)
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
                        Button("Edit details", systemImage: "pencil") { editing = .details }
                    }
                    if entry.status == .attended {
                        Button("Rate & caption", systemImage: "star") { editing = .recap }
                    }
                    Button("Remove show", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(Ink.paper)
                        .frame(width: 36, height: 36)
                        .background(.black.opacity(0.35), in: Circle())
                }
            }
        }
        .confirmationDialog("Remove this show?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                deleteTick += 1
                try? store.delete(entry)
                dismiss()
            }
        } message: {
            Text("It’ll be removed from all your devices.")
        }
        .sheet(item: $editing) { sheet in
            switch sheet {
            case .details:
                NavigationStack { ManualEntryView(editing: entry) { _ in } }
                    .presentationBackground(Ink.night)
            case .recap:
                RecapEditor(entry: entry)
                    .presentationBackground(Ink.night)
                    .presentationDetents([.medium, .large])
            }
        }
        .task(id: entry.id) { await loadSetlist(entry) }
    }

    // MARK: - Panels

    private func countdownPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker(entry.phase() == .dayOf ? "It’s today" : "Countdown", color: Ink.ember)
            CountdownDigits(start: entry.start, end: entry.end, size: 64)
            Text("Counting to ~8 PM doors, local time.")
                .font(Typeface.serif(15, italic: true))
                .foregroundStyle(Ink.faint)
        }
    }

    @ViewBuilder
    private func recapPanel(_ entry: Entry) -> some View {
        Button { editing = .recap } label: {
            VStack(alignment: .leading, spacing: 12) {
                Kicker("Your night", color: Ink.ember)
                if let rating = entry.rating {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(rating)").font(Typeface.numerals(72)).foregroundStyle(Ink.paper)
                        Text("/10").font(Typeface.headline(22)).foregroundStyle(Ink.faint)
                    }
                }
                if let caption = entry.caption, !caption.isEmpty {
                    Text("“\(caption)”")
                        .font(Typeface.serif(21, italic: true))
                        .foregroundStyle(Ink.paper)
                        .multilineTextAlignment(.leading)
                }
                if !entry.isRecapped {
                    Text("How was it? Rate it while it’s still ringing in your ears.")
                        .font(Typeface.serif(19, italic: true))
                        .foregroundStyle(Ink.dim)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text("Rate this show").font(.system(size: 16, weight: .heavy).width(.condensed))
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                    }
                    .foregroundStyle(Ink.ember)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Ink.stage, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Ink.hairline))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    @ViewBuilder
    private func setlistPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Setlist").font(Typeface.headline(28)).foregroundStyle(Ink.paper)
                Spacer()
                if case let .loaded(s) = setlist {
                    Kicker("\(s.sets.reduce(0) { $0 + $1.songs.count }) songs", color: Ink.faint)
                }
            }
            Rule()
            switch setlist {
            case .idle, .loading:
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4).fill(Ink.stage)
                        .frame(width: CGFloat([180, 140, 220, 160, 120, 200][i]), height: 18)
                }
                .redacted(reason: .placeholder)
            case .empty:
                Text(entry.event?.isPrivate == true ? "Added by hand — no setlist on record." : "No setlist on record for this one.")
                    .font(Typeface.serif(17, italic: true)).foregroundStyle(Ink.dim)
            case .offline:
                Text("The setlist will load when you’re back online.")
                    .font(Typeface.serif(17, italic: true)).foregroundStyle(Ink.dim)
            case let .loaded(s):
                SetlistBody(setlist: s)
            }
        }
    }

    private func actions(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            if entry.event?.isPrivate == true {
                GhostButton(title: "Edit") { editing = .details }
            } else if entry.status == .attended {
                GhostButton(title: "Edit recap") { editing = .recap }
            }
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Remove").font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.faint)
            }
        }
        .padding(.top, 8)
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
            withAnimation(.smooth) {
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

    var body: some View {
        GeometryReader { geo in
            let pull = max(0, geo.frame(in: .scrollView).minY)
            ZStack(alignment: .bottomLeading) {
                PosterArt(seed: entry.title)
                LinearGradient(colors: [.clear, Ink.night.opacity(0.4), Ink.night], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Kicker(entry.event?.type == .festival ? "Festival" : "Live", color: Ink.ember)
                        Text("·").foregroundStyle(Ink.faint)
                        Kicker(label(phase), color: Ink.paper.opacity(0.8))
                    }
                    Text(entry.title.uppercased())
                        .font(Typeface.display(84))
                        .foregroundStyle(Ink.paper)
                        .lineLimit(3)
                        .minimumScaleFactor(0.4)
                    if let venue = entry.event?.venue {
                        Text(venue.name)
                            .font(Typeface.headline(22))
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

    private func label(_ p: ShowPhase) -> String {
        switch p {
        case .going: "Got tickets"
        case .countdown: "Counting down"
        case .dayOf: "Today"
        case .recap: "Fresh memory"
        case .archive: "In the archive"
        }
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
                                .font(Typeface.numerals(15))
                                .foregroundStyle(Ink.faint)
                                .frame(width: 26, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(Typeface.headline(20)).foregroundStyle(Ink.paper)
                                if let note = song.cover.map({ "\($0) cover" }) ?? song.info {
                                    Text(note).font(Typeface.serif(14, italic: true)).foregroundStyle(Ink.faint)
                                }
                            }
                        }
                    }
                }
            }
            if let url = setlist.url.flatMap(URL.init(string:)) {
                Link(destination: url) {
                    Kicker("Setlist via setlist.fm ↗", color: Ink.faint, size: 10)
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
