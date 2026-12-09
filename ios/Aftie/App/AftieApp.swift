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
        .animation(.smooth(duration: 0.6), value: model.phase)
    }
}
