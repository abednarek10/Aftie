import AftieCore
import AftieDesign
import SwiftUI

/// Settings & privacy (DESIGN §3.10, §4.14): one page, plain language, no Form chrome. This first
/// version carries the privacy statements, sign out and the credits; export, delete, counting rules
/// and nudges join it in Wave D.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var signingOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Kicker(Copy.Settings.title, color: Ink.ember)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .black))
                            .foregroundStyle(Ink.dim)
                            .frame(width: 44, height: 44)
                            .background(Ink.stage, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }

                section("Your privacy, plainly") {
                    ForEach(Copy.Settings.privacy, id: \.self) { line in
                        Text(line)
                            .type(.serifM)
                            .foregroundStyle(Ink.paper)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                section(Copy.Settings.bringInMore) {
                    Button {
                        dismiss()
                        model.deepLink = .scan
                    } label: {
                        HStack(spacing: 6) {
                            Text(Copy.GotMore.scanAgain).type(.headlineS)
                            Image(systemName: "arrow.right").font(.system(size: 12, weight: .black))
                        }
                        .foregroundStyle(Ink.ember)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("settings.scanAgain")
                    Text(Copy.Settings.photosNote)
                        .type(.serifS)
                        .foregroundStyle(Ink.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("Your data") {
                    Button {
                        signingOut = true
                        Task {
                            dismiss()
                            await model.signOut()
                        }
                    } label: {
                        Text(Copy.Settings.signOut)
                            .type(.headlineS)
                            .foregroundStyle(Ink.ember)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(signingOut)
                    .accessibilityIdentifier("settings.signOut")
                    Text(Copy.Settings.signOutNote)
                        .type(.serifS)
                        .foregroundStyle(Ink.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("Credits") {
                    Text(Copy.Settings.credits)
                        .type(.serifS)
                        .foregroundStyle(Ink.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(version)
                        .type(.kickerS)
                        .foregroundStyle(Ink.faint)
                }
            }
            .padding(20)
        }
        .background(Ink.night.ignoresSafeArea())
        .accessibilityIdentifier("settings")
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Aftie \(v) (\(b))"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Rule()
            Text(title)
                .type(.headlineL)
                .foregroundStyle(Ink.paper)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
