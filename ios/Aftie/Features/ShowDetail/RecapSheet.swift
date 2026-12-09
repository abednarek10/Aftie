import AftieCore
import AftieDesign
import SwiftUI

/// Rate and keep one line in under 15 seconds (DESIGN §4.8). Replaces the 1–10 grid: five bars,
/// stored 1–10. The keyboard never comes up on its own; "Keep it" sits in the thumb zone.
struct RecapSheet: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: Entry

    @State private var rating: Int?
    @State private var line: String
    @State private var keptTick = 0
    @FocusState private var lineFocused: Bool
    private let isEditing: Bool

    init(entry: Entry) {
        self.entry = entry
        _rating = State(initialValue: entry.rating)
        _line = State(initialValue: entry.caption ?? "")
        isEditing = entry.isRecapped
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Kicker(Copy.Recap.kicker, color: Ink.ember)
                    Text(entry.title.uppercased())
                        .type(.displayM)
                        .foregroundStyle(Ink.paper)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Text(Copy.Recap.question)
                        .type(.serifL)
                        .foregroundStyle(Ink.paper.opacity(0.85))
                    RatingMeter(rating: $rating, size: .full)
                    if let label = RatingMeterMath.label(rating) {
                        Kicker(label, color: Ink.dim)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("", text: $line, prompt: Text(Copy.Recap.placeholder).foregroundStyle(Ink.faint), axis: .vertical)
                            .type(.serifL)
                            .foregroundStyle(Ink.paper)
                            .tint(Ink.ember)
                            .lineLimit(1...4)
                            .focused($lineFocused)
                            .accessibilityIdentifier("recap.line")
                            .onChange(of: line) { _, new in
                                if new.count > Copy.Recap.lineLimit { line = String(new.prefix(Copy.Recap.lineLimit)) }
                            }
                        Rule()
                        HStack {
                            Text(Copy.Recap.privacy).font(.footnote).foregroundStyle(Ink.dim)
                            Spacer()
                            if line.count >= Copy.Recap.counterFrom {
                                Text("\(line.count)/\(Copy.Recap.lineLimit)").type(.numeralsS).foregroundStyle(Ink.dim)
                            }
                        }
                    }
                }
                .padding(20)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            EmberButton(title: isEditing ? Copy.Recap.save : Copy.Recap.keep, fullWidth: true, action: keep)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .accessibilityIdentifier("recap.keep")
        }
        .background(Ink.night.ignoresSafeArea())
        .haptic(.success, trigger: keptTick)
    }

    private func keep() {
        try? store.updateRecap(entry, rating: rating, caption: line)
        keptTick += 1
        if let n = store.showNumber(for: entry) {
            AccessibilityNotification.Announcement(Copy.Recap.kept(n)).post()
        }
        dismiss()
    }
}
