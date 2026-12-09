import AftieCore
import AftieDesign
import AftieIngest
import SwiftUI

/// "First night" Home (DESIGN §2.2): no shows yet, still no blank state. No. 0 in the masthead, a
/// sample stub showing what the archive becomes, one line, and the search field right here on Home.
struct FirstNightView: View {
    let onAdded: (Entry) -> Void
    let onOpen: (UUID) -> Void
    let onByHand: (String) -> Void

    @State private var controller: SearchController
    @FocusState private var focused: Bool

    init(store: ShowStore, onAdded: @escaping (Entry) -> Void, onOpen: @escaping (UUID) -> Void,
         onByHand: @escaping (String) -> Void) {
        self.onAdded = onAdded
        self.onOpen = onOpen
        self.onByHand = onByHand
        _controller = State(initialValue: SearchController(store: store))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SampleStub()
                .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 10) {
                Text(Copy.FirstNight.title)
                    .type(.displayM)
                    .foregroundStyle(Ink.paper)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.firstNight")
                Text(Copy.FirstNight.body)
                    .type(.serifM)
                    .foregroundStyle(Ink.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)

            SearchField(controller: controller, placeholder: Copy.FirstNight.field, focused: $focused)
                .padding(.horizontal, 20)
                .padding(.top, 24)
            SearchResults(controller: controller, onChoose: choose, onByHand: onByHand)
        }
        .task { await controller.start() }
    }

    private func choose(_ row: SearchRow) {
        switch controller.choose(row) {
        case let .added(entry):
            focused = false
            controller.query = ""
            onAdded(entry)
        case let .open(id):
            onOpen(id)
        case .failed:
            break
        }
    }
}

/// "Show #1 goes here.": a stub at 60% with a dashed ember edge, so the empty archive already looks
/// like what it will become.
struct SampleStub: View {
    var body: some View {
        ZStack(alignment: .leading) {
            StubShape(tearWidth: StubRow.tearWidth)
                .fill(Ink.stage)
            StubShape(tearWidth: StubRow.tearWidth)
                .stroke(Ink.ember, style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
            StubPerforation(tearWidth: StubRow.tearWidth)
                .stroke(Ink.perforation, style: StubPerforation.style)
            HStack(spacing: 0) {
                VStack(spacing: 1) {
                    Text("No.").type(.kickerS).foregroundStyle(Ink.dim)
                    Text(StubNumber.format(1)).type(.numeralsM).foregroundStyle(Ink.paper)
                }
                .frame(width: StubRow.tearWidth)
                Text(Copy.FirstNight.sampleStub)
                    .type(.headlineM)
                    .foregroundStyle(Ink.paper)
                    .padding(.leading, 16)
                Spacer()
            }
        }
        .frame(height: 88)
        .opacity(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Copy.FirstNight.sampleStub)
        .accessibilityIdentifier("home.sampleStub")
    }
}

/// A section-level empty state: a small editorial card with one clear action.
struct EmptyCard: View {
    let kicker: String
    let title: String
    let message: String
    let cta: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Kicker(kicker, color: Ink.ember)
                Spacer()
                EqualizerBars(bars: 5, color: Ink.paper.opacity(0.5))
                    .scaleEffect(0.45, anchor: .trailing)
                    .frame(height: 26)
            }
            Text(title)
                .type(.displayM)
                .foregroundStyle(Ink.paper)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(message)
                .type(.serifM)
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(cta).type(.headlineS)
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                }
                .foregroundStyle(Ink.ember)
                .frame(minHeight: 44)
            }
            .buttonStyle(PressableStyle())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Ink.hairline))
    }
}
