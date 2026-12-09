import AftieCore
import AftieDesign
import SwiftData
import SwiftUI

@main
struct AftieApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.container)
                .preferredColorScheme(.dark)
                .tint(Ink.ember)
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.onForeground() }
            if phase == .background { model.onBackground() }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await model.backgroundRefresh()
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Ink.night.ignoresSafeArea()
            switch model.phase {
            case .signedOut:
                SignInView()
                    .transition(.opacity)
            case .signedIn:
                if let store = model.store {
                    HomeView()
                        .environment(store)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .opacity))
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if model.options.uiTesting { LaunchMetricsProbe(summary: model.launchSummary) }
        }
        .motion(.smooth(duration: Motion.slow), value: model.phase)
        // T2: everything that isn't needed for the first frame starts here (ARCHITECTURE §2.1).
        .task { await model.startServices() }
    }
}

/// UI-test-only readout of `LaunchClock` (`LaunchTests` reads its accessibility value).
private struct LaunchMetricsProbe: View {
    let summary: String

    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.01))
            .frame(width: 2, height: 2)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Launch metrics")
            .accessibilityValue(summary)
            .accessibilityIdentifier("launch.metrics")
    }
}
