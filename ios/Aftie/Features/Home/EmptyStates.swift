import AftieCore
import AftieDesign
import SwiftUI

/// Brand-new user. The whole screen is the prompt.
struct FirstShowEmptyState: View {
    let onAdd: (AddMode) -> Void
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                PosterArt(seed: "the lights are down", showGlyph: false)
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 14) {
                    EqualizerBars()
                    Text("THE LIGHTS ARE DOWN.")
                        .font(Typeface.display(72))
                        .foregroundStyle(Ink.paper)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                    Text("Add the next show you’ve got a ticket for — or the one you still talk about.")
                        .font(Typeface.serif(19, italic: true))
                        .foregroundStyle(Ink.paper.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(22)
            }
            .frame(height: 460)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 16)
            .scaleEffect(appeared ? 1 : 0.97)
            .opacity(appeared ? 1 : 0)

            VStack(spacing: 12) {
                EmberButton(title: "I’ve got a ticket", systemImage: "ticket.fill", fullWidth: true) { onAdd(.going) }
                GhostButton(title: "Log a show I’ve been to") { onAdd(.attended) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
        }
        .onAppear {
            withAnimation(.spring(response: 0.8, dampingFraction: 0.85)) { appeared = true }
        }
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
                .font(Typeface.display(40))
                .foregroundStyle(Ink.paper)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(message)
                .font(Typeface.serif(17, italic: true))
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(cta).font(.system(size: 16, weight: .heavy).width(.condensed))
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .black))
                }
                .foregroundStyle(Ink.ember)
                .padding(.top, 4)
            }
            .buttonStyle(PressableStyle())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Ink.hairline))
    }
}
