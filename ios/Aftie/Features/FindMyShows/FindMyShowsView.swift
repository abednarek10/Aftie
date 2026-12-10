import AftieCore
import AftieDesign
import AftieIngest
import SwiftUI
import UIKit

/// Find my shows as one full-screen layer (DESIGN §4.2): the primer, then the reveal. `rescan` (from
/// "Got more?" or Settings) skips the primer.
struct FindMyShowsFlow: View {
    enum Mode: String, Identifiable {
        case onboarding, rescan
        var id: String { rawValue }
    }

    let mode: Mode
    /// Called when the layer should go: how many shows were kept, and whether to open search next.
    let onFinish: (_ kept: Int, _ search: Bool) -> Void
    @State private var model: FindMyShowsModel

    init(mode: Mode, store: ShowStore, env: ScanEnvironment, backend: Backend, onFinish: @escaping (Int, Bool) -> Void) {
        self.mode = mode
        self.onFinish = onFinish
        _model = State(initialValue: FindMyShowsModel(store: store, env: env, backend: backend))
    }

    var body: some View {
        ZStack {
            Ink.night.ignoresSafeArea()
            switch model.phase {
            case .primer where mode == .onboarding:
                FindMyShowsPrimer(onFind: { Task { await model.start() } }, onSkip: { onFinish(0, false) })
                    .transition(.opacity)
            case .declined:
                if mode == .onboarding {
                    // Everything declined: straight to the first-night Home (DESIGN §2.2), never a blank page.
                    Color.clear.onAppear { onFinish(0, false) }
                } else {
                    DeclinedPanel(onDone: { onFinish(0, false) })
                }
            default:
                RevealView(model: model, onFinish: onFinish)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: Motion.base), value: model.phase)
        .task {
            if mode == .rescan, model.phase == .primer { await model.start() }
        }
    }
}

// MARK: - Primer

/// F2: the primer *is* the permission priming. It names both permissions and the promise before any
/// system prompt appears.
struct FindMyShowsPrimer: View {
    let onFind: () -> Void
    let onSkip: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            PosterWall()
                .ignoresSafeArea()
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Ink.night.opacity(0.85), location: 0.4),
                                   .init(color: Ink.night, location: 0.6)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Kicker(Copy.FindMyShows.kicker, color: Ink.ember)
                Text(Copy.FindMyShows.title)
                    .type(.displayM)
                    .foregroundStyle(Ink.paper)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("findMyShows.title")
                Text(Copy.FindMyShows.body)
                    .type(.serifM)
                    .foregroundStyle(Ink.dim)
                    .fixedSize(horizontal: false, vertical: true)
                EmberButton(title: Copy.FindMyShows.primary, fullWidth: true, action: onFind)
                    .accessibilityIdentifier("findMyShows.primary")
                    .padding(.top, 8)
                Button(action: onSkip) {
                    Text(Copy.FindMyShows.secondary)
                        .type(.headlineS)
                        .foregroundStyle(Ink.paper)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("findMyShows.secondary")
                Text(Copy.FindMyShows.finePrint)
                    .type(.serifS)
                    .foregroundStyle(Ink.faint)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }
}

/// Generic, blurred posters drifting upward (no real data). Still under Reduce Motion and in UI tests.
struct PosterWall: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    private var animates: Bool { !reduceMotion && !ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    var body: some View {
        GeometryReader { geo in
            let w = max(40, (geo.size.width - 24) / 3)
            HStack(alignment: .top, spacing: 12) {
                ForEach(0..<3, id: \.self) { col in
                    VStack(spacing: 12) {
                        ForEach(0..<5, id: \.self) { row in
                            PosterArt(seed: "wall-\(col)-\(row)", showGlyph: false)
                                .frame(width: w, height: w * 4 / 3)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .offset(y: (drift ? -140 : 0) - (col == 1 ? 60 : 0))
                }
            }
            .blur(radius: 18)
            .onAppear {
                guard animates else { return }
                withAnimation(.linear(duration: 24).repeatForever(autoreverses: true)) { drift = true }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Reveal

struct RevealView: View {
    let model: FindMyShowsModel
    let onFinish: (Int, Bool) -> Void
    @State private var stacked: Int?
    @State private var plusOpen = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                notes.padding(.top, 16)
                if !model.board.upcoming.isEmpty { comingUp.padding(.top, 28) }
                ForEach(model.board.years) { section in
                    yearSection(section).padding(.top, 24)
                }
                if model.isWorking && model.board.years.isEmpty { skeletons.padding(.top, 24) }
                if !model.board.questions.isEmpty { questions.padding(.top, 32) }
                if model.phase == .done && model.board.found == 0 { zero.padding(.top, 24) }
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Ink.night.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { bottom }
        .overlay {
            if let stacked {
                StackOverlay(count: stacked).transition(Motion.stampTransition)
            }
        }
        .haptic(.arrival, trigger: model.arrivals)
        .haptic(.success, trigger: stacked)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Kicker(model.isWorking ? model.kicker : Copy.FindMyShows.kicker, color: Ink.ember)
                Spacer()
                Button { onFinish(0, false) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(Ink.dim)
                        .frame(width: 44, height: 44)
                        .background(Ink.stage, in: Circle())
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("reveal.close")
            }
            if model.isWorking {
                FaderLine(isActive: true)
                    .frame(height: 2)
                    .transition(.opacity)
            }
            Text(model.counter)
                .type(.displayL)
                .foregroundStyle(Ink.paper)
                .lineLimit(3)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(Motion.roll, value: model.board.found)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("reveal.counter")
            if model.phase == .done, let first = model.board.earliest {
                Text(Copy.Reveal.earliest(first.title, year: first.year))
                    .type(.serifM)
                    .foregroundStyle(Ink.dim)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: Notes (limited, photos off, Aftie Plus)

    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.photoAccess == .limited {
                NoteRow(text: Copy.Reveal.limited, action: Copy.Reveal.pickPhotos) {
                    Task { await model.pickMorePhotos() }
                }
                .accessibilityIdentifier("reveal.limited")
            } else if model.phase != .asking && !model.photoAccess.canRead {
                NoteRow(text: Copy.Reveal.photosOff, action: Copy.Reveal.openSettings) { openSettings() }
                    .accessibilityIdentifier("reveal.photosOff")
            }
            if model.phase != .asking && model.calendarAccess == .denied && model.photoAccess.canRead {
                NoteRow(text: Copy.Reveal.calendarOff, action: Copy.Reveal.openSettings) { openSettings() }
            }
            if model.window.limitedByPlan && model.phase == .done {
                PlusRow(open: $plusOpen)
            }
        }
        .padding(.horizontal, 20)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: Sections

    private var comingUp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Copy.Reveal.comingUp)
                .type(.headlineL)
                .foregroundStyle(Ink.paper)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(model.board.upcoming) { card in
                        RevealCardView(card: card) { model.toggle(card.id) }
                            .frame(width: 164)
                            .transition(Motion.dealTransition)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func yearSection(_ section: RevealYear<CatalogEventDTO>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .lastTextBaseline) {
                Text(String(section.year))
                    .type(.displayL)
                    .foregroundStyle(Ink.paper.opacity(0.16))
                Spacer()
                Kicker(Copy.showCount(section.cards.count), color: Ink.dim)
            }
            .padding(.horizontal, 20)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(section.cards) { card in
                    RevealCardView(card: card) { model.toggle(card.id) }
                        .transition(Motion.dealTransition)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var skeletons: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(0..<4, id: \.self) { _ in SkeletonBlock(height: 220, cornerRadius: 18) }
        }
        .padding(.horizontal, 16)
        .accessibilityHidden(true)
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Copy.Reveal.questions)
                .type(.headlineL)
                .foregroundStyle(Ink.paper)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.board.questions) { card in
                QuestionCard(card: card, onYes: { model.confirm(card.id) }, onNo: { model.dismiss(card.id) })
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
    }

    private var zero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Copy.Reveal.zeroTitle)
                .type(.displayM)
                .foregroundStyle(Ink.paper)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("reveal.zero")
            Text(Copy.Reveal.zeroBody)
                .type(.serifM)
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
    }

    // MARK: Bottom (thumb zone)

    private var bottom: some View {
        VStack(spacing: 10) {
            if model.phase == .done {
                if model.board.keepCount > 0 {
                    EmberButton(title: Copy.Reveal.keepAll(model.board.keepCount), fullWidth: true) { keep() }
                        .accessibilityIdentifier("reveal.keepAll")
                        .disabled(stacked != nil)
                } else {
                    EmberButton(title: model.board.found == 0 ? Copy.GotMore.search : Copy.Reveal.done, fullWidth: true) {
                        onFinish(0, model.board.found == 0)
                    }
                    .accessibilityIdentifier("reveal.done")
                }
                Button { onFinish(0, true) } label: {
                    HStack(spacing: 6) {
                        Text(Copy.Reveal.gotMore).type(.headlineS).foregroundStyle(Ink.paper)
                        Text(Copy.GotMore.search).type(.serifS).foregroundStyle(Ink.dim)
                        Image(systemName: "arrow.right").font(.system(size: 12, weight: .black)).foregroundStyle(Ink.ember)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("reveal.gotMore")
            } else {
                Text(model.kicker)
                    .type(.serifS)
                    .foregroundStyle(Ink.dim)
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(LinearGradient(colors: [Ink.night.opacity(0), Ink.night], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }

    private func keep() {
        guard stacked == nil else { return }
        Task {
            let n = await model.keepAll()
            withAnimation(Motion.stamp) { stacked = n }
            try? await Task.sleep(for: .seconds(Motion.ceremony))
            onFinish(n, false)
        }
    }
}

/// A poster card: tap to keep or un-keep.
struct RevealCardView: View {
    let card: RevealCard<CatalogEventDTO>
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    PosterArt(seed: card.title)
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    check.padding(10)
                }
                Text(card.title)
                    .type(.headlineS)
                    .foregroundStyle(Ink.paper)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(placeLine)
                    .type(.kickerS)
                    .foregroundStyle(Ink.dim)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if card.resolved.unresolved {
                    Text(Copy.Reveal.offline).type(.serifS).foregroundStyle(Ink.faint)
                } else if let evidence = Copy.Reveal.evidence(photos: card.photoCount) {
                    Text(evidence).type(.serifS).foregroundStyle(Ink.faint)
                }
            }
            .opacity(card.kept ? 1 : 0.55)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .haptic(.selection, trigger: card.kept)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.title). \(placeLine)")
        .accessibilityValue(card.kept ? "Kept" : "Not kept")
        .accessibilityAddTraits(card.kept ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("reveal.card")
    }

    private var placeLine: String {
        ([card.venue, card.day.shortText].compactMap { $0 }).joined(separator: " · ")
    }

    private var check: some View {
        ZStack {
            Circle().fill(card.kept ? Ink.ember : Ink.night.opacity(0.55))
            Circle().strokeBorder(card.kept ? Ink.ember : Ink.paper.opacity(0.6), lineWidth: 1.5)
            if card.kept {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .black)).foregroundStyle(Ink.night)
            }
        }
        .frame(width: 28, height: 28)
    }
}

/// "Was this a show?": dashed edge, two answers.
struct QuestionCard: View {
    let card: RevealCard<CatalogEventDTO>
    let onYes: () -> Void
    let onNo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(card.title).type(.headlineM).foregroundStyle(Ink.paper).lineLimit(2)
            Text(([card.venue, card.day.longText].compactMap { $0 }).joined(separator: " · "))
                .type(.serifS)
                .foregroundStyle(Ink.dim)
            if let evidence = Copy.Reveal.evidence(photos: card.photoCount) {
                Text(evidence).type(.serifS).foregroundStyle(Ink.faint)
            }
            HStack(spacing: 16) {
                Button(action: onYes) {
                    Text(Copy.Reveal.yes).type(.headlineS).foregroundStyle(Ink.ember).frame(minHeight: 44)
                }
                .accessibilityIdentifier("reveal.question.yes")
                Button(action: onNo) {
                    Text(Copy.Reveal.no).type(.headlineS).foregroundStyle(Ink.dim).frame(minHeight: 44)
                }
                .accessibilityIdentifier("reveal.question.no")
            }
            .buttonStyle(PressableStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Ink.ember.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 5])))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reveal.question")
    }
}

/// One quiet line with one link.
struct NoteRow: View {
    let text: String
    let action: String
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .type(.serifS)
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onTap) {
                HStack(spacing: 6) {
                    Text(action).type(.headlineS)
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .black))
                }
                .foregroundStyle(Ink.ember)
                .frame(minHeight: 44)
            }
            .buttonStyle(PressableStyle())
        }
    }
}

/// Aftie Plus, once, quietly (DECISIONS D1): what the free scan covered, what Plus adds. No timer,
/// no badge, nothing in the way of keeping what was found.
struct PlusRow: View {
    @Binding var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rule()
            Kicker(Copy.Plus.kicker, color: Ink.ember)
            Text(Copy.Plus.line)
                .type(.serifS)
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
            if open {
                Text(Copy.Plus.soon)
                    .type(.serifS)
                    .foregroundStyle(Ink.paper)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            } else {
                Button { withAnimation(.smooth) { open = true } } label: {
                    HStack(spacing: 6) {
                        Text(Copy.Plus.action).type(.headlineS)
                        Image(systemName: "arrow.right").font(.system(size: 12, weight: .black))
                    }
                    .foregroundStyle(Ink.paper)
                    .frame(minHeight: 44)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reveal.plus")
    }
}

/// "34 shows. Your archive is open."
struct StackOverlay: View {
    let count: Int

    var body: some View {
        ZStack {
            Ink.night.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(StubNumber.format(count))
                    .type(.numeralsXL)
                    .foregroundStyle(Ink.ember)
                Text(Copy.Reveal.stack(count))
                    .type(.headlineL)
                    .foregroundStyle(Ink.paper)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reveal.stack")
    }
}

/// A re-scan with photos and calendar both off: say so plainly, point at Settings, ask nothing.
struct DeclinedPanel: View {
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text(Copy.Reveal.zeroTitle)
                .type(.displayM)
                .foregroundStyle(Ink.paper)
                .fixedSize(horizontal: false, vertical: true)
            NoteRow(text: Copy.GotMore.photosOff, action: Copy.Reveal.openSettings) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            EmberButton(title: Copy.Reveal.done, fullWidth: true, action: onDone)
                .accessibilityIdentifier("reveal.done")
        }
        .padding(20)
        .accessibilityIdentifier("reveal.declined")
    }
}
