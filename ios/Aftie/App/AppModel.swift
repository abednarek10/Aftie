import AftieCore
import BackgroundTasks
import Foundation
import Observation
import SwiftData

/// App-wide state: who's signed in, and the services scoped to that user.
///
/// Launch path (ARCHITECTURE §2.1): `init` opens SwiftData and reads one UserDefaults string,
/// nothing else. A returning user's store is allocated (no fetches beyond a pending count) so
/// Home renders from cache on the first frame. Everything else (Supabase client, auth, sync,
/// widget, connectivity, background refresh, MetricKit) starts in `startServices()`, which
/// `RootView` calls after the first frame.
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
        /// "Scan photos and calendar again" (Settings, Got more?).
        case scan
    }

    private(set) var phase: Phase = .signedOut
    private(set) var store: ShowStore?
    var deepLink: DeepLink?
    /// LaunchClock readout, exposed to UI tests through a hidden accessibility element.
    private(set) var launchSummary = ""

    let container: ModelContainer
    let backend: Backend
    let options: LaunchOptions
    /// Photos, calendar and the Aftie Plus stub for Find my shows (fixtures under `-scan:` in DEBUG).
    let scan: ScanEnvironment
    let connectivity = Connectivity()
    private let services: AppServices
    private let defaults: UserDefaults
    private let widget = WidgetBridge()
    @ObservationIgnored private var servicesStarted = false
    /// The on-disk store couldn't be opened and was moved aside (reported once, as a diagnostic).
    @ObservationIgnored var storeRecovered = false
    @ObservationIgnored private var observingAuth = false

    private static let lastUserKey = "session.lastUserID"
    private static let findMyShowsKey = "onboarding.findMyShowsOffered"

    /// Find my shows is offered once, to a brand-new archive. Afterwards it lives in "Got more?" and Settings.
    var findMyShowsOffered: Bool {
        get { defaults.bool(forKey: Self.findMyShowsKey) }
        set { defaults.set(newValue, forKey: Self.findMyShowsKey) }
    }

    /// Auth is built lazily (first sign-in tap, or `startServices()` for a signed-in user).
    var auth: AuthService? { services.auth }

    /// Production init.
    convenience init() {
        let options = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        #if DEBUG
        if options.fakeBackend {
            self.init(fakeWith: options)
            return
        }
        #endif
        let clients = SupabaseClientProvider()
        let opened = AftieSchema.openRecovering()
        self.init(
            container: opened.container,
            backend: LazyBackend { SupabaseBackend(client: clients.client) },
            services: AppServices(clients: clients),
            options: options,
            defaults: .standard,
            scan: .device()
        )
        storeRecovered = opened.recovered
    }

    init(container: ModelContainer, backend: Backend, services: AppServices, options: LaunchOptions = LaunchOptions(),
         defaults: UserDefaults = .standard, scan: ScanEnvironment = .device()) {
        self.container = container
        self.backend = backend
        self.services = services
        self.options = options
        self.defaults = defaults
        self.scan = scan

        connectivity.onReconnect = { [weak self] in self?.store?.sync.kick() }
        services.metrics.onRows = { [weak self] rows in
            guard let model = self else { return }
            Task { @MainActor in model.store?.fileDiagnostics(rows) }
        }

        // Offline-first: if we remember who was signed in, go straight to their cached shows.
        // Only the remembered id is read here; the Keychain session is checked after the first frame.
        if let uid = defaults.string(forKey: Self.lastUserKey).flatMap(UUID.init(uuidString:)) {
            activate(uid, startWork: false)
        }
    }

    // MARK: - Launch

    /// Called once from `RootView.task`, i.e. after the first frame.
    func startServices() async {
        guard !servicesStarted else { return }
        servicesStarted = true
        LaunchClock.shared.markFirstFrame()
        await Task.yield()

        connectivity.start()
        services.metrics.register()

        #if DEBUG
        // UI tests and the screenshot tour: `-openURL:aftie://show/<id>` once Home is up.
        if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-openURL:") }),
           let url = URL(string: String(arg.dropFirst("-openURL:".count))) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.handle(url: url)
            }
        }
        #endif

        if case .signedIn = phase {
            if let auth = services.auth {
                // The Keychain session wins over the remembered id (someone else may have signed in).
                if let uid = auth.storedUserID { activate(uid, startWork: false) }
                observeAuth(auth)
            }
            runSessionWork()
        }
    }

    /// Home (or Sign in) appeared: one runloop turn later the app is interactive.
    func markInteractive() {
        Task { @MainActor [weak self] in
            await Task.yield()
            LaunchClock.shared.markInteractive()
            self?.launchSummary = LaunchClock.shared.snapshot.summary
        }
    }

    // MARK: - Session

    func didSignIn(userID: UUID, displayName: String?) {
        activate(userID, startWork: true)
        store?.setDisplayNameIfProvided(displayName)
        if let auth = services.auth { observeAuth(auth) }
    }

    func signOut() async {
        await services.auth?.signOut()
        tearDown()
    }

    /// Activate services for a user. Idempotent. `startWork: false` only allocates (launch path).
    func activate(_ userID: UUID, startWork: Bool = true) {
        if case .signedIn(userID) = phase, store != nil {
            if startWork { runSessionWork() }
            return
        }

        // A different person on this device: their data must not mingle with the last person's.
        let previous = defaults.string(forKey: Self.lastUserKey)
        if let previous, previous != userID.uuidString { wipeLocalData() }
        defaults.set(userID.uuidString, forKey: Self.lastUserKey)

        let context = container.mainContext
        let sync = SyncEngine(context: context, backend: backend)
        let store = ShowStore(userID: userID, context: context, backend: backend, sync: sync, widget: widget)
        self.store = store
        phase = .signedIn(userID)

        if startWork { runSessionWork() }
    }

    /// The per-session work that must never run before the first frame.
    private func runSessionWork() {
        guard let store else { return }
        container.mainContext.backfillEntryEventIDs() // Stage 1 rows, once, after the first frame
        if storeRecovered {
            storeRecovered = false
            let ctx = MetricsSubscriber.context()
            store.fileDiagnostics([DiagnosticRow(appVersion: ctx.appVersion, osVersion: ctx.osVersion, deviceClass: ctx.deviceClass,
                                                 kind: "store_recovered", signature: nil, payload: [:])])
        }
        store.promoteFinishedShows() // also refreshes the widget
        store.sync.kick()
        BackgroundRefresh.schedule()
    }

    private func observeAuth(_ auth: AuthService) {
        guard !observingAuth else { return }
        observingAuth = true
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

    private func tearDown() {
        store?.sync.stop() // nothing may write into the store we're about to wipe
        wipeLocalData()
        defaults.removeObject(forKey: Self.lastUserKey)
        defaults.removeObject(forKey: Self.findMyShowsKey)
        store = nil
        phase = .signedOut
    }

    /// Privacy: on sign-out, nothing about the user stays on the device.
    private func wipeLocalData() {
        let ctx = container.mainContext
        try? ctx.delete(model: PendingMutation.self)
        try? ctx.delete(model: EntryPhoto.self)
        try? ctx.delete(model: IngestDismissal.self)
        try? ctx.delete(model: SyncCursor.self)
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
        // The launch-time `.active` transition is handled by startServices(), after the first frame.
        guard servicesStarted, let store else { return }
        store.promoteFinishedShows()
        store.sync.kick()
        widget.detectNewWidgets { [weak store] family in
            store?.track("widget_added", ["family": family])
        }
        BackgroundRefresh.schedule()
    }

    /// The app went to the background: an open undo window closes now (DESIGN §3.11).
    func onBackground() {
        store?.flushRemovals()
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
        case "scan": deepLink = .scan
        case "show":
            if let id = UUID(uuidString: url.lastPathComponent) { deepLink = .show(id) }
        default: break
        }
    }
}

#if DEBUG
extension AppModel {
    /// UI tests and demos: in-memory store, in-memory `FakeBackend`, no Supabase, no Keychain,
    /// and a seeded user whose shows are already "cached" locally and on the fake server.
    convenience init(fakeWith options: LaunchOptions) {
        let defaults = UserDefaults(suiteName: "com.aftie.uitesting") ?? .standard
        defaults.removePersistentDomain(forName: "com.aftie.uitesting")
        let container = try! AftieSchema.container(inMemory: true)
        let seed = PreviewSeed.named(options.seed)
        // The seeded scan (`-scan:nights`): a fake library and calendar, and a server that knows their shows.
        var scan = ScanEnvironment.device(plus: options.aftiePlus)
        var resolveCatalog: [CatalogEventDTO] = []
        if options.scan != nil {
            let (env, fixture) = ScanEnvironment.fixture(options.scan, permissions: options.permissions, plus: options.aftiePlus)
            scan = env
            resolveCatalog = fixture.catalog
        }
        let args = ProcessInfo.processInfo.arguments
        let backend = FakeBackend(seedEntries: seed.entries, catalog: seed.catalog, searchDelay: args.contains("-slowSearch") ? 1.5 : 0,
                                  resolveCatalog: resolveCatalog,
                                  resolveDelay: args.contains("-staggerResolve") ? 2.5 : args.contains("-slowResolve") ? 0.3 : 0,
                                  resolveStagger: args.contains("-staggerResolve"))
        self.init(
            container: container,
            backend: backend,
            services: AppServices(clients: nil),
            options: options,
            defaults: defaults,
            scan: scan
        )
        if let user = seed.user {
            activate(user, startWork: false)
            seed.populate(container.mainContext)
        }
    }
}
#endif

enum BackgroundRefresh {
    static let identifier = "com.aftie.app.refresh"

    /// Ask for a run shortly after local midnight-ish, when shows have "ended".
    static func schedule(now: Date = .now) {
        LaunchClock.shared.noteWork("bgtask.schedule")
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        request.earliestBeginDate = cal.date(byAdding: .hour, value: 4, to: tomorrow)
        try? BGTaskScheduler.shared.submit(request)
    }
}
