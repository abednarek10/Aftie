import SwiftUI

/// "Removed. Undo" (DESIGN §3.11, copy D13). Undo replaces confirmation dialogs: the action happens
/// at once and stays reversible for `UndoToast.lifetime` seconds. The host owns the timer.
public struct UndoToast: View {
    let message: String
    let actionTitle: String
    let action: () -> Void
    @State private var taps = 0

    public static let lifetime: Double = 6

    public init(message: String, actionTitle: String = "Undo", action: @escaping () -> Void) {
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(spacing: 16) {
            Text(message)
                .type(.headlineS)
                .foregroundStyle(Ink.paper)
            Button {
                taps += 1
                action()
            } label: {
                Text(actionTitle)
                    .type(.headlineS)
                    .foregroundStyle(Ink.ember)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("undo.button")
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .background(Ink.stage, in: Capsule())
        .overlay(Capsule().strokeBorder(Ink.hairline))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .haptic(.secondary, trigger: taps)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("undo.toast")
    }
}
