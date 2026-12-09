import AftieCore
import BackgroundTasks
import Foundation
import Observation
import SwiftData

/// App-wide state: who's signed in, and the services scoped to that user.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case signedOut
        case signedIn(UUID)
    }

    enum DeepLink: Equatable {
        case add
        case show(UUID)
    }

    private(set) var phase: Phase = .signedOut
    private(set) var store: ShowStore?
    var deepLink: DeepLink?

    let container: ModelContainer
    let auth: AuthService?
    let backend: Backend
    let connectivity = Connectivity()
    private let widget = WidgetBridge()

    private static let lastUserKey = "session.lastUserID"

    /// Production init.
    convenience init() {
        let client = AppConfig.makeClient()
        let container: ModelContainer
        do {
            container = try AftieSchema.container()
        } catch {
            // A corrupt local cache must never brick the app: the server has everything.
            container = try! AftieSchema.container(inMemory: true)
        }
        self.init(container: container, backend: SupabaseBackend(client: client), auth: AuthService(client: client))
    }

    init(container: ModelContainer, backend: Backend, auth: AuthService?) {
        self.container = container
        self.backend = backend
        self.auth = auth

        connectivity.onReconnect = { [weak self] in self?.store?.sync.kick() }

        // Offline-first: if we have a stored session (or remember who was signed in), go straight
        // to their cached shows. Network is never required to open the app.
        let remembered = UserDefaults.standard.string(forKey: Self.lastUserKey).flatMap(UUID.init(uuidString:))
        if let uid = auth?.storedUserID ?? remembered {
            activate(uid)
        }

        if let auth {
            Task { [weak self] in
                for await change in auth.changes() {
                    guard let self else { return }
                    if change.signedOut {
                        self.tearDown()
                    } else if let uid = change.userID {
                        self.activate(uid)
                    }
                }
            }
        }
    }

    // MARK: - Session

    func didSignIn(userID: UUID, displayName: String?) {
        activate(userID)
        store?.setDisplayNameIfProvided(displayName)
    }

    func signOut() async {
        await auth?.signOut()
        tearDown()
    }

    /// Activate services for a user. Idempotent.
    func activate(_ userID: UUID) {
        if case .signedIn(userID) = phase, store != nil { return }

        // A different person on this device: their data must not mingle with the last person's.
        let previous = UserDefaults.standard.string(forKey: Self.lastUserKey)
        if let previous, previous != userID.uuidString { wipeLocalData() }
        UserDefaults.standard.set(userID.uuidString, forKey: Self.lastUserKey)

        let context = container.mainContext
        let sync = SyncEngine(context: context, backend: backend)
        let store = ShowStore(userID: userID, context: context, backend: backend, sync: sync, widget: widget)
        self.store = store
        phase = .signedIn(userID)

        store.promoteFinishedShows()
        store.refreshWidget()
        sync.kick()
        BackgroundRefresh.schedule()
    }

    private func tearDown() {
        wipeLocalData()
        UserDefaults.standard.removeObject(forKey: Self.lastUserKey)
        store = nil
        phase = .signedOut
    }

    /// Privacy: on sign-out, nothing about the user stays on the device.
    private func wipeLocalData() {
        let ctx = container.mainContext
        try? ctx.delete(model: PendingMutation.self)
        try? ctx.delete(model: CachedSetlist.self)
        try? ctx.delete(model: Entry.self)
        try? ctx.delete(model: LineupSlot.self)
        try? ctx.delete(model: LiveEvent.self)
        try? ctx.delete(model: Artist.self)
        try? ctx.delete(model: Venue.self)
        try? ctx.delete(model: LocalProfile.self)
        try? ctx.save()
        widget.clear()
    }

    // MARK: - Lifecycle hooks

    func onForeground() {
        guard let store else { return }
        store.promoteFinishedShows()
        store.sync.kick()
        widget.detectNewWidgets { [weak store] family in
            store?.track("widget_added", ["family": family])
        }
        BackgroundRefresh.schedule()
    }

    /// Daily background refresh: flip finished shows to attended, sync, refresh widget.
    func backgroundRefresh() async {
        BackgroundRefresh.schedule()
        guard let store else { return }
        store.promoteFinishedShows()
        await store.sync.sync()
        store.refreshWidget()
    }

    func handle(url: URL) {
        guard url.scheme == "aftie" else { return }
        switch url.host {
        case "add": deepLink = .add
        case "show":
            if let id = UUID(uuidString: url.lastPathComponent) { deepLink = .show(id) }
        default: break
        }
    }
}

enum BackgroundRefresh {
    static let identifier = "com.aftie.app.refresh"

    /// Ask for a run shortly after local midnight-ish, when shows have "ended".
    static func schedule(now: Date = .now) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        request.earliestBeginDate = cal.date(byAdding: .hour, value: 4, to: tomorrow)
        try? BGTaskScheduler.shared.submit(request)
    }
}
