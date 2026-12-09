import AftieCore
import AftieDesign
import SwiftUI

/// Minimal recap edit for Stage 1: rating (1–10) + caption. Photos come in a later stage.
struct RecapEditor: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: Entry

    @State private var rating: Int?
    @State private var caption: String

    init(entry: Entry) {
        self.entry = entry
        _rating = State(initialValue: entry.rating)
        _caption = State(initialValue: entry.caption ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Kicker("Your night", color: Ink.ember)
                Spacer()
                Button("Save") { save() }
                    .font(.system(size: 16, weight: .heavy).width(.condensed))
                    .foregroundStyle(Ink.ember)
            }

            Text(entry.title.uppercased())
                .font(Typeface.display(40))
                .foregroundStyle(Ink.paper)
                .lineLimit(2)
                .minimumScaleFactor(0.5)

            VStack(alignment: .leading, spacing: 10) {
                Kicker("Rating")
                HStack(spacing: 6) {
                    ForEach(1...10, id: \.self) { n in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { rating = rating == n ? nil : n }
                        } label: {
                            Text("\(n)")
                                .font(Typeface.numerals(18))
                                .foregroundStyle((rating ?? 0) >= n ? Ink.night : Ink.dim)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background((rating ?? 0) >= n ? Ink.ember : Ink.stage, in: RoundedRectangle(cornerRadius: 10))
                                .scaleEffect(rating == n ? 1.08 : 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .sensoryFeedback(.selection, trigger: rating)
            }

            VStack(alignment: .leading, spacing: 8) {
                Kicker("Caption")
                TextField("", text: $caption, prompt: Text("The moment you’ll still talk about…").foregroundStyle(Ink.faint), axis: .vertical)
                    .font(Typeface.serif(20, italic: true))
                    .foregroundStyle(Ink.paper)
                    .lineLimit(3...8)
                Rule()
                Text("Private. Only you can see this.")
                    .font(.footnote)
                    .foregroundStyle(Ink.faint)
            }
            Spacer()
        }
        .padding(20)
        .padding(.top, 8)
    }

    private func save() {
        try? store.updateRecap(entry, rating: rating, caption: String(caption.prefix(2000)))
        dismiss()
    }
}
