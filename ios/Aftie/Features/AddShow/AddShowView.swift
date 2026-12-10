import AftieCore
import AftieDesign
import AftieIngest
import SwiftUI

/// The Add layer (DESIGN §4.4): one field that finds any show, upcoming or past. The date decides
/// the status, so there is no Going / Already went toggle. Two taps and a few letters for most shows.
struct AddShowView: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Tapping a show you already have opens it (after this layer goes away).
    let onOpenShow: (UUID) -> Void

    @State private var controller: SearchController
    @State private var stamp: Stamp?
    @State private var addedTick = 0
    @State private var path: [ManualRoute] = []
    @State private var canPaste = false
    @FocusState private var focused: Bool

    struct ManualRoute: Hashable { let prefill: String }
    struct Stamp: Equatable { let title: String; let line: String }

    init(store: ShowStore, onOpenShow: @escaping (UUID) -> Void) {
        self.onOpenShow = onOpenShow
        _controller = State(initialValue: SearchController(store: store))
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 0) {
                header
                SearchField(controller: controller, placeholder: Copy.Add.placeholder, focused: $focused) {
                    if !controller.hasResults, !controller.query.trimmed.isEmpty {
                        path.append(ManualRoute(prefill: controller.query.trimmed))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                ScrollView {
                    if canPaste { PasteLinkRow { controller.paste($0) } }
                    SearchResults(controller: controller, onChoose: choose, onByHand: { path.append(ManualRoute(prefill: $0)) })
                        .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Ink.night.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ManualRoute.self) { route in
                ManualEntryView(prefill: route.prefill, status: .going) { entry in
                    celebrate(entry)
                }
            }
        }
        .overlay {
            if let stamp {
                StampOverlay(title: stamp.title, line: stamp.line).transition(Motion.stampTransition)
            }
        }
        .haptic(.success, trigger: addedTick)
        .task {
            canPaste = Pasteboard.hasLink
            // The keyboard comes up with the sheet: the field is the whole point of this layer.
            focused = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350)) // a sheet can refuse focus mid-presentation
                if !focused { focused = true }
            }
            await controller.start()
        }
    }

    private var header: some View {
        HStack {
            Kicker(Copy.Add.kicker, color: Ink.ember)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(Ink.dim)
                    .frame(width: 44, height: 44)
                    .background(Ink.stage, in: Circle())
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("add.close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private func choose(_ row: SearchRow) {
        switch controller.choose(row) {
        case let .added(entry):
            celebrate(entry)
        case let .open(id):
            dismiss()
            onOpenShow(id)
        case .failed:
            break
        }
    }

    private func celebrate(_ entry: Entry) {
        focused = false
        addedTick += 1
        withAnimation(Motion.stamp) {
            stamp = Stamp(title: entry.title, line: StampOverlay.line(for: entry, store: store))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.stampHold) { dismiss() }
        // A dismiss that lands while the keyboard is still animating away can be dropped by SwiftUI
        // (seen as a flaky AddShowTapBudgetTests on CI). Ask once more; on a gone sheet it's a no-op.
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.stampHold + 0.8) { dismiss() }
    }
}
