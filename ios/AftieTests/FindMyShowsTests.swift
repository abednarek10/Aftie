import AftieCore
import AftieIngest
import Foundation
import SwiftData
import Testing
@testable import Aftie

/// Find my shows end to end on the hosted app (M8 acceptance): seeded photo library and calendar,
/// the fake server's `/resolve`, the reveal's state, and what "Keep all" writes and sends.
@MainActor
@Suite("Find my shows", .serialized)
struct FindMyShowsTests {
    let user = UUID()

    private func make(_ permissions: String = "granted", plus: Bool = false)
        throws -> (phone: Device, backend: FakeBackend, model: FindMyShowsModel, env: ScanEnvironment) {
        let (env, fixture) = ScanEnvironment.fixture("nights", permissions: permissions, plus: plus)
        let backend = FakeBackend(resolveCatalog: fixture.catalog)
        let phone = try Device(user: user, backend: backend)
        return (phone, backend, FindMyShowsModel(store: phone.store, env: env, backend: backend), env)
    }

    private var clear: Int { ScanFixture.clearNights }
    private var fewPhotos: Int { ScanFixture.fewPhotoNights }

    @Test func theRevealPreChecksClearNightsAndAsksAboutTheRest() async throws {
        let (phone, _, model, _) = try make()
        await model.start()
        #expect(model.phase == .done)
        let board = model.board
        #expect(board.upcoming.count == 2, "the calendar's two upcoming shows: Coming up")
        #expect(board.questions.count == fewPhotos, "a few photos at a venue: Was this a show?")
        #expect(board.found == clear + fewPhotos + 2)
        #expect(board.keepCount == clear + 2, "clear nights and ticketed calendar shows are pre-checked")
        #expect(board.years.first?.year == ShowDay.today().year || board.years.first?.year == ShowDay.today().year - 1)
        #expect(board.years.map(\.year) == board.years.map(\.year).sorted(by: >), "newest year first")
        #expect(model.window.limitedByPlan, "the free scan looked back a year")
        #expect(model.counter == Copy.Reveal.counter(board.found))
        #expect(board.earliest != nil)
        await phone.sync.shutdown()
    }

    @Test func onlyTuplesLeaveThePhoneInBatchesOfAtMost25() async throws {
        let (phone, backend, model, _) = try make()
        await model.start()
        let calls = await backend.resolveCalls
        let bodies = await backend.resolveBodies
        #expect(!calls.isEmpty)
        #expect(calls.allSatisfy { $0.count <= 25 })
        #expect(calls.reduce(0) { $0 + $1.count } == clear + fewPhotos + 2)
        for body in bodies {
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(Set(json.keys) == ["tuples"])
            for tuple in try #require(json["tuples"] as? [[String: Any]]) {
                #expect(Set(tuple.keys).isSubset(of: ["artist", "venue", "city", "venue_ext", "day"]), "\(tuple.keys)")
            }
            let text = String(decoding: body, as: UTF8.self)
            for leak in ["\"lat\"", "\"lng\"", "51.46", "-0.11", "fixture-", "cloud", "photo", "Ticketmaster", "standup", "Dentist", "20:30"] {
                #expect(!text.contains(leak), "\(leak) left the phone: \(text.prefix(200))")
            }
        }
        await phone.sync.shutdown()
    }

    @Test func keepAllWritesOneBatchWithPhotoPointersAndBucketedAnalytics() async throws {
        let (phone, backend, model, _) = try make()
        await model.start()
        let added = await model.keepAll()
        #expect(added == clear + 2)
        let entries = phone.entries()
        #expect(entries.count == clear + 2)
        #expect(entries.filter { $0.status == .attended }.count == clear)
        #expect(entries.filter { $0.addedViaRaw == "photos" }.count == clear)
        #expect(entries.filter { $0.addedViaRaw == "calendar" }.count == 2)
        let photos = try phone.ctx.fetch(FetchDescriptor<EntryPhoto>())
        #expect(photos.count == clear * ShowStore.photosPerShow, "three photos, evenly spaced through each night")
        #expect(photos.allSatisfy { $0.cloudIdentifier == "cloud:\($0.localIdentifier)" })

        await phone.sync.sync()
        #expect(await backend.serverEntries().count == clear + 2)
        let sent = await backend.photos
        #expect(sent.count == clear * ShowStore.photosPerShow)
        #expect(sent.allSatisfy { $0.cloudIdentifier.hasPrefix("cloud:") }, "only the opaque cloud identifier syncs")
        let names = await backend.analytics.map(\.name)
        for name in ["onboarding_scan_started", "permission_photos", "permission_calendar", "onboarding_scan_found",
                     "onboarding_shows_added"] {
            #expect(names.contains(name), "\(name)")
        }
        let addedEvent = await backend.analytics.first { $0.name == "onboarding_shows_added" }
        #expect(addedEvent?.properties == ["count": "21+"], "counts go out as buckets")
        #expect(!names.contains("show_added"), "one event per batch, not per show")
        await phone.sync.shutdown()
    }

    @Test func aDeclinedPermissionIsNeverAskedForAgain() async throws {
        let (phone, backend, model, env) = try make("denied")
        await model.start()
        #expect(model.phase == .declined)
        #expect(await backend.resolveCalls.isEmpty, "nothing to read, nothing sent")
        let photos = try #require(env.photos as? FixturePhotoSource)
        let calendar = try #require(env.calendar as? FixtureCalendarSource)
        #expect(photos.prompts == 1 && calendar.prompts == 1)

        // "Scan photos and calendar again" later: still declined, and no second prompt.
        let again = FindMyShowsModel(store: phone.store, env: env, backend: backend)
        await again.start()
        #expect(again.phase == .declined)
        #expect(photos.prompts == 1 && calendar.prompts == 1, "a declined permission is never re-asked")
        await phone.sync.shutdown()
    }

    @Test func calendarOnlySaysSo() async throws {
        let (phone, _, model, _) = try make("calendarOnly")
        await model.start()
        #expect(model.phase == .done)
        #expect(model.board.found == 2)
        #expect(model.counter == "WE FOUND 2 SHOWS IN YOUR CALENDAR.")
        await phone.sync.shutdown()
    }

    @Test func aftiePlusReachesPastTheFirstYear() async throws {
        let (phone, _, model, _) = try make(plus: true)
        await model.start()
        #expect(!model.window.limitedByPlan)
        #expect(model.board.found == clear + fewPhotos + 2 + ScanFixture.olderNights)
        await phone.sync.shutdown()
    }

    @Test func aRescanHidesWhatWasKeptAndForgetsWhatWasDismissed() async throws {
        let (phone, backend, model, env) = try make()
        await model.start()
        await model.keepAll()
        let second = FindMyShowsModel(store: phone.store, env: env, backend: backend)
        await second.start()
        #expect(second.board.found == fewPhotos, "only the unanswered questions come back")
        #expect(second.board.alreadyArchived == clear + 2)
        let doomed = try #require(second.board.questions.first)
        second.dismiss(doomed.id)
        let third = FindMyShowsModel(store: phone.store, env: env, backend: backend)
        await third.start()
        #expect(third.board.found == fewPhotos - 1, "Not a show never comes back")
        await phone.sync.shutdown()
    }

    @Test func offlineTheScanStillFindsNightsAndKeepsThemAsPrivateShows() async throws {
        let (phone, backend, model, _) = try make()
        await backend.setOnline(false)
        await model.start()
        #expect(model.phase == .done)
        #expect(model.board.found == clear + fewPhotos + 2, "clustering is on the phone")
        #expect(model.board.keepCount == 0, "never pre-checked without a catalog match")
        #expect(model.board.questions.allSatisfy { $0.resolved.unresolved })
        let first = try #require(model.board.questions.first)
        model.confirm(first.id)
        #expect(await model.keepAll() == 1)
        let entry = try #require(phone.entries().first)
        #expect(entry.event?.isPrivate == true)
        #expect(entry.event?.venue?.name == first.venue)
        await phone.sync.shutdown()
    }

    @Test func photoPicksAreEvenlySpaced() {
        #expect(ShowStore.evenlySpaced(Array(0..<7), count: 3) == [0, 3, 6])
        #expect(ShowStore.evenlySpaced([1, 2], count: 3) == [1, 2])
        #expect(ShowStore.evenlySpaced(Array(0..<10), count: 1) == [0])
    }
}
