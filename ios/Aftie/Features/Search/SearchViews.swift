import AftieCore
import AftieDesign
import AftieIngest
import SwiftUI
import UIKit

/// The one field (DESIGN §4.4): display type, a `FaderLine` as its underline while a request is in
/// flight. No spinner, no mode toggle.
struct SearchField: View {
    @Bindable var controller: SearchController
    let placeholder: String
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                TextField("", text: $controller.query, prompt: Text(placeholder).foregroundStyle(Ink.faint))
                    .type(.displayM)
                    .foregroundStyle(Ink.paper)
                    .tint(Ink.ember)
                    .focused(focused)
                    .accessibilityIdentifier("add.search")
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                    .submitLabel(.search)
                    .onSubmit(onSubmit)
                if !controller.query.isEmpty {
                    Button { controller.query = "" } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .black))
                            .foregroundStyle(Ink.dim)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Clear")
                }
            }
            FaderLine(isActive: controller.isFetching)
        }
    }
}

/// Results under the field, grouped by what the date says, with the by-hand row always last.
struct SearchResults: View {
    let controller: SearchController
    let onChoose: (SearchRow) -> Void
    let onByHand: (String) -> Void

    private var trimmed: String { controller.query.trimmed }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            linkSection
            if trimmed.isEmpty, controller.linkRows.isEmpty {
                Text(Copy.Add.hint)
                    .type(.serifM)
                    .foregroundStyle(Ink.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }
            ForEach(Array(controller.rows.enumerated()), id: \.element.id) { index, row in
                if index == 0 || controller.rows[index - 1].group != row.group {
                    groupHeader(row.group)
                }
                ResultRow(row: row) { onChoose(row) }
                    .transition(.opacity)
            }
            if controller.showsSkeleton {
                VStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in SkeletonBlock(height: 56, cornerRadius: 12) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .accessibilityIdentifier("add.skeleton")
            }
            notice
            if controller.suggestsYear {
                quiet(Copy.Add.furtherBack)
            }
            if !trimmed.isEmpty {
                Button { onByHand(trimmed) } label: {
                    HStack {
                        Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .bold))
                        Text(Copy.Add.byHand(trimmed))
                            .type(.headlineS)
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
                .accessibilityIdentifier("add.byHand")
            }
        }
        .animation(.smooth(duration: 0.25), value: controller.rows.map(\.id))
    }

    @ViewBuilder
    private var linkSection: some View {
        switch controller.linkPhase {
        case .resolving:
            VStack(alignment: .leading, spacing: 8) {
                Kicker(Copy.Add.paste, color: Ink.ember)
                SkeletonBlock(height: 56, cornerRadius: 12)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        case .unreadable:
            quiet(Copy.Add.linkUnreadable)
        case .offline:
            quiet(Copy.Add.offline)
        case .idle:
            if !controller.linkRows.isEmpty {
                Kicker(Copy.Add.paste, color: Ink.ember)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                ForEach(controller.linkRows) { row in
                    ResultRow(row: row) { onChoose(row) }
                }
            }
        }
    }

    @ViewBuilder
    private var notice: some View {
        switch controller.phase {
        case .offline: quiet(Copy.Add.offline)
        case .failed: quiet(Copy.Add.failed)
        case .loaded where controller.rows.isEmpty: quiet(Copy.Add.noResults(trimmed))
        default: EmptyView()
        }
    }

    private func groupHeader(_ group: SearchRow.Group) -> some View {
        let title: String
        switch group {
        case .yours: title = Copy.Add.yours
        case .comingUp: title = Copy.Add.comingUp
        case .alreadyBeen: title = Copy.Add.alreadyBeen
        }
        return Kicker(title, color: Ink.dim)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 4)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .type(.serifM)
            .foregroundStyle(Ink.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .accessibilityIdentifier("add.notice")
    }
}

struct ResultRow: View {
    let row: SearchRow
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                DateBlock(day: row.day, showYear: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .type(.headlineM)
                        .foregroundStyle(Ink.paper)
                        .lineLimit(1)
                    if let place = row.place {
                        Text(place)
                            .font(.subheadline)
                            .foregroundStyle(Ink.dim)
                            .lineLimit(1)
                    }
                    if row.songCount > 0, row.group != .comingUp {
                        Kicker(Copy.Show.songs(row.songCount), color: Ink.dim, size: 9)
                    }
                }
                Spacer(minLength: 8)
                if row.isYours {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .black))
                        Kicker(Copy.Add.alreadyYours, color: Ink.dim, size: 9)
                    }
                    .foregroundStyle(Ink.dim)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(Ink.night)
                        .frame(width: 36, height: 36)
                        .background(Ink.ember, in: Circle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("add.result.\(row.id.uuidString)")
    }
}

/// "Paste ticket link" (DESIGN §3.1). Shown only when the pasteboard holds a URL; checking `hasURLs`
/// doesn't trigger the paste alert, and `PasteButton` grants access without one.
struct PasteLinkRow: View {
    let onPaste: (URL) -> Void

    var body: some View {
        HStack {
            Text(Copy.Add.paste)
                .type(.headlineS)
                .foregroundStyle(Ink.paper)
            Spacer()
            PasteButton(payloadType: URL.self) { urls in
                guard let url = urls.first else { return }
                Task { @MainActor in onPaste(url) }
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .tint(Ink.ember)
            .accessibilityIdentifier("add.paste")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

/// *Stamp*: the ember flood when a show is kept (DESIGN §5.8, copy A12/A13).
struct StampOverlay: View {
    let title: String
    let line: String

    var body: some View {
        ZStack {
            Ink.ember.ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 44, weight: .black))
                Text(title.uppercased())
                    .type(.displayL)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                Text(line)
                    .type(.serifL)
                    .opacity(0.85)
            }
            .foregroundStyle(Ink.night)
            .padding(28)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("add.stamp")
    }

    /// What the stamp says for a show just kept.
    @MainActor
    static func line(for entry: Entry, store: ShowStore, today: ShowDay = .today()) -> String {
        if entry.status == .going {
            return Copy.stamp(daysToGo: max(0, today.days(until: entry.start)), showNumber: nil)
        }
        return Copy.stamp(daysToGo: nil, showNumber: store.showNumber(for: entry))
    }
}

enum Pasteboard {
    /// Doesn't read the pasteboard, so no paste alert.
    static var hasLink: Bool { UIPasteboard.general.hasURLs }
}
