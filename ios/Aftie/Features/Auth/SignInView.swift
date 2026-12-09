import AftieCore
import AftieDesign
import AuthenticationServices
import CryptoKit
import SwiftUI

/// The first screen. One line of copy, one button. Then straight into adding a show.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var nonce = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var appeared = false

    var body: some View {
        ZStack {
            StageLights()
                .ignoresSafeArea()
            Grain(opacity: 0.09).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Kicker("For people who live for live", color: Ink.ember, size: 12)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                Text("AFTIE")
                    .type(.displayXXL)
                    .foregroundStyle(Ink.paper)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(.top, 4)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 24)
                Text("Every show you’ve been to. Every show you’re counting down to.")
                    .type(.serifL)
                    .foregroundStyle(Ink.paper.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 16)

                Spacer().frame(height: 48)

                SignInWithAppleButton(.continue) { request in
                    nonce = Nonce.random()
                    // Apple may hide the real email behind a relay; we never store it in our tables.
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = Nonce.sha256(nonce)
                } onCompletion: { result in
                    handle(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 56)
                .clipShape(Capsule())
                .disabled(isWorking)
                .opacity(appeared ? (isWorking ? 0.6 : 1) : 0)

                // Working state is the fader under the button, never a spinner.
                FaderLine(isActive: isWorking)
                    .opacity(isWorking ? 1 : 0)
                    .padding(.horizontal, 28)
                    .padding(.top, 10)

                Text(error ?? "Private by default. Nothing leaves your phone unless you post it.")
                    .font(.footnote)
                    .foregroundStyle(error == nil ? Ink.dim : Ink.ember)
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .onAppear {
            model.markInteractive()
            withAnimation(.spring(response: 0.9, dampingFraction: 0.8).delay(0.1)) { appeared = true }
        }
        .haptic(.error, trigger: error)
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case let .success(auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                error = "Apple didn’t return a token. Try again."
                return
            }
            let name = cred.fullName.flatMap { PersonNameComponentsFormatter().string(from: $0).nilIfEmpty }
            isWorking = true
            Task {
                defer { isWorking = false }
                do {
                    guard let auth = model.auth else { return }
                    let uid = try await auth.signInWithApple(idToken: token, rawNonce: nonce)
                    model.didSignIn(userID: uid, displayName: name)
                } catch {
                    self.error = error.isOfflineError ? "You’re offline. Connect once to sign in." : "Couldn’t sign in. Try again."
                }
            }
        case let .failure(err):
            if (err as? ASAuthorizationError)?.code == .canceled { return }
            error = "Couldn’t sign in. Try again."
        }
    }
}

/// Slow-drifting stage lights.
private struct StageLights: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animates = MotionPolicy.current(reduceMotion: reduceMotion).animatesAmbient
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animates)) { ctx in
            let t = animates ? ctx.date.timeIntervalSinceReferenceDate : 0
            ZStack {
                Ink.night
                RadialGradient(colors: [Ink.ember.opacity(0.75), .clear], center: UnitPoint(x: 0.2 + 0.08 * sin(t / 3), y: 0.08),
                               startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Color(hue: 0.83, saturation: 0.7, brightness: 0.7).opacity(0.55), .clear],
                               center: UnitPoint(x: 0.9 + 0.06 * cos(t / 4), y: 0.32 + 0.05 * sin(t / 5)),
                               startRadius: 0, endRadius: 380)
                LinearGradient(colors: [.clear, Ink.night.opacity(0.9), Ink.night], startPoint: .center, endPoint: .bottom)
            }
        }
    }
}

enum Nonce {
    static func random(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        precondition(SecRandomCopyBytes(kSecRandomDefault, length, &bytes) == errSecSuccess)
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
