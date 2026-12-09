import AftieCore
import AftieDesign
import SwiftUI

/// Add a show in under 10 seconds: type → tap → done.
struct AddShowView: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var status: EntryStatus
    @State private var query = ""
    @State private var phase: SearchPhase = .idle
    @State private var results: [SearchResultDTO] = []
    @State private var added: AddedShow?
    @State private var addedTick = 0
    @State private var path: [ManualRoute] = []
    @FocusState private var focused: Bool

    init(initialStatus: EntryStatus) {
        _status = State(initialValue: initialStatus)
    }

    enum SearchPhase: Equatable { case idle, loading, loaded, offline, failed }
    struct ManualRoute: Hashable { let prefill: String }
    struct AddedShow: Equatable { let title: String; let subtitle: String }

    private struct SearchKey: Equatable { let q: String; let status: EntryStatus }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 0) {
                header
                searchField
                    .padding(.top, 18)
                // The only sign of a search in flight: an ember sweep along the hairline. No spinner.
                FaderLine(isActive: phase == .loading).padding(.horizontal, 20).padding(.top, 6)
                resultsList
            }
            .background(Ink.night.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ManualRoute.self) { route in
                ManualEntryView(prefill: route.prefill, status: status) { entry in
                    celebrate(title: entry.title, subtitle: entry.event?.venue?.name ?? entry.start.shortText)
                }
            }
        }
        .overlay { if let added { AddedOverlay(show: added).transition(Motion.stampTransition) } }
        .haptic(.success, trigger: addedTick)
        .task(id: SearchKey(q: query, status: status)) { await search() }
        .onAppear { focused = true }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Kicker("Add a show", color: Ink.ember)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(Ink.dim)
                        .frame(width: 34, height: 34)
                        .background(Ink.stage, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            StatusToggle(status: $status)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            TextField("", text: $query, prompt: Text(status == .going ? "Who are you seeing?" : "Who did you see?")
                .foregroundStyle(Ink.faint))
                .type(.displayM)
                .foregroundStyle(Ink.paper)
                .tint(Ink.ember)
                .focused($focused)
                .accessibilityIdentifier("add.search")
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .submitLabel(.search)
                .onSubmit {
                    if results.isEmpty, !query.trimmed.isEmpty { path.append(ManualRoute(prefill: query.trimmed)) }
                }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Ink.dim)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Results

    private var resultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                switch phase {
                case .idle where query.trimmed.count < 2:
                    hint
                case .offline:
                    notice("You’re offline.", "Add it by hand — it’ll sync when you’re back.")
                case .failed:
                    notice("Search hiccuped.", "Add it by hand, or try again in a moment.")
                case .loaded where results.isEmpty:
                    notice(status == .going ? "No upcoming dates found." : "No setlists found.",
                           status == .going ? "Upcoming listings are thin — add it by hand in four taps."
                                            : "Try adding the year, e.g. “\(query.trimmed) 2019”.")
                default:
                    ForEach(results) { r in
                        ResultRow(result: r, alreadyAdded: store.entry(forEventID: r.eventID) != nil) { add(r) }
                        Rule().padding(.leading, 84)
                    }
                }

                if query.trimmed.count >= 1 {
                    Button { path.append(ManualRoute(prefill: query.trimmed)) } label: {
                        HStack {
                            Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .bold))
                            Text("Add “\(query.trimmed)” by hand")
                                .font(.system(size: 16, weight: .bold).width(.condensed))
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                        }
                        .foregroundStyle(Ink.ember)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                }
            }
            .animation(.smooth(duration: 0.25), value: results.map(\.id))
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Artist, festival, or venue.")
                .type(.serifM)
                .foregroundStyle(Ink.dim)
            Text(status == .going ? "Try “Fred again..” or “Primavera”." : "Add a year to narrow it down: “Phish 1997”.")
                .font(.subheadline)
                .foregroundStyle(Ink.dim)
        }
        .padding(20)
    }

    private func notice(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).type(.headlineM).foregroundStyle(Ink.paper)
            Text(body).font(Typeface.serif(17, italic: true)).foregroundStyle(Ink.dim)
        }
        .padding(20)
    }

    // MARK: - Actions

    private func search() async {
        let q = query.trimmed
        guard q.count >= 2 else {
            results = []
            phase = .idle
            return
        }
        // Debounce: .task(id:) cancels this when the query changes.
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        phase = .loading
        do {
            let found = try await store.search(q, status: status)
            guard !Task.isCancelled else { return }
            results = found
            phase = .loaded
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            phase = error.isOfflineError ? .offline : .failed
        }
    }

    private func add(_ r: SearchResultDTO) {
        do {
            let entry = try store.add(r, status: status)
            celebrate(title: entry.title, subtitle: r.venue?.name ?? r.startsOn.shortText)
        } catch {
            phase = .failed
        }
    }

    private func celebrate(title: String, subtitle: String) {
        focused = false
        addedTick += 1
        withAnimation(Motion.stamp) {
            added = AddedShow(title: title, subtitle: subtitle)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.stampHold) { dismiss() }
    }
}

/// Going ↔ Already went. A physical-feeling segmented switch.
struct StatusToggle: View {
    @Binding var status: EntryStatus
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            segment(.going, "Going")
            segment(.attended, "Already went")
        }
        .padding(4)
        .background(Ink.stage, in: Capsule())
        .overlay(Capsule().strokeBorder(Ink.hairline))
        .haptic(.selection, trigger: status)
    }

    private func segment(_ value: EntryStatus, _ label: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { status = value }
        } label: {
            Text(label)
                .font(.system(size: 15, weight: .heavy).width(.condensed))
                .foregroundStyle(status == value ? Ink.night : Ink.dim)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background {
                    if status == value {
                        Capsule().fill(Ink.paper).matchedGeometryEffect(id: "pill", in: ns)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

private struct ResultRow: View {
    let result: SearchResultDTO
    let alreadyAdded: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                DateBlock(day: result.startsOn, showYear: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.type == .festival ? result.name : result.artist.name)
                        .font(Typeface.headline(21))
                        .foregroundStyle(Ink.paper)
                        .lineLimit(1)
                    Text([result.venue?.name, result.venue?.city].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(Ink.dim)
                        .lineLimit(1)
                    if result.songCount > 0 {
                        Kicker("\(result.songCount) songs", color: Ink.dim, size: 9)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(alreadyAdded ? Ink.dim : Ink.ember)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .disabled(alreadyAdded)
    }
}

/// Full-sheet confirmation flash.
private struct AddedOverlay: View {
    let show: AddShowView.AddedShow

    var body: some View {
        ZStack {
            Ink.ember.ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 44, weight: .black))
                Text(show.title.uppercased())
                    .font(Typeface.display(54))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.5)
                Text(show.subtitle)
                    .font(Typeface.serif(18, italic: true))
                    .opacity(0.8)
            }
            .foregroundStyle(Ink.night)
            .padding(28)
        }
    }
}
