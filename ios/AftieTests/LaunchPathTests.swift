import AftieCore
import Foundation
import SwiftData
import Testing
@testable import Aftie

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func increment() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}

/// ARCHITECTURE §2.1: nothing but SwiftData and one UserDefaults string before the first frame.
@MainActor
@Suite("Launch path", .serialized)
struct LaunchPathTests {
    private func entryCount(_ container: ModelContainer) -> Int {
        (try? container.mainContext.fetchCount(FetchDescriptor<Entry>())) ?? 0
    }

    @Test func lazyBackendIsBuiltOnFirstUseOnly() async throws {
        let built = Counter()
        let fake = FakeBackend()
        let lazy = LazyBackend {
            built.increment()
            return fake
        }
        #expect(built.value == 0, "creating the backend must not build the network stack")
        _ = try await lazy.pullChanges(since: 0, limit: 500)
        _ = try await lazy.pullChanges(since: 0, limit: 500)
        #expect(built.value == 1)
    }

    @Test func seededReturningUserSurvivesTheFirstSync() async throws {
        let seed = PreviewSeed.returning()
        let container = try AftieSchema.container(inMemory: true)
        let backend = FakeBackend(seedEntries: seed.entries)
        seed.populate(container.mainContext)
        #expect(entryCount(container) == 5)

        let sync = SyncEngine(context: container.mainContext, backend: backend)
        await sync.sync()
        #expect(sync.lastSyncedAt != nil)
        #expect(entryCount(container) == 5, "local cache and fake server agree, so the merge deletes nothing")
    }

    @Test func appModelOpensFromCacheAndDefersWorkUntilServicesStart() async throws {
        let suite = "com.aftie.tests.launch-path"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(PreviewSeed.userID.uuidString, forKey: "session.lastUserID")

        let container = try AftieSchema.container(inMemory: true)
        let model = AppModel(container: container, backend: FakeBackend(), services: AppServices(clients: nil), defaults: defaults)
        #expect(model.phase == .signedIn(PreviewSeed.userID), "the remembered user opens straight to their cached shows")
        #expect(model.store != nil)
        #expect(model.store?.sync.lastSyncedAt == nil, "no sync before the first frame")
        #expect(model.auth == nil, "no Supabase client without a provider")

        await model.startServices()
        await model.store?.sync.sync()
        #expect(model.store?.sync.lastSyncedAt != nil, "services start after the first frame")
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func diagnosticsRideTheOutboxWithoutAUserID() async throws {
        let container = try AftieSchema.container(inMemory: true)
        let backend = FakeBackend()
        let sync = SyncEngine(context: container.mainContext, backend: backend)
        let store = ShowStore(userID: UUID(), context: container.mainContext, backend: backend, sync: sync, widget: WidgetBridge())
        let row = DiagnosticRow(appVersion: "0.1.0 (1)", osVersion: "18.2.0", deviceClass: "iphone", kind: "hang",
                                signature: "hang|-|Aftie+0x10", payload: ["hang_ms": "900"])
        store.fileDiagnostics([row])
        await sync.sync()
        let filed = await backend.diagnostics
        #expect(filed == [row])
        let json = String(data: try JSONEncoder().encode(row), encoding: .utf8) ?? ""
        #expect(!json.contains("user"), "client_diagnostics rows never carry a user id")
        #expect(json.contains("\"device_class\":\"iphone\""))
    }
}
