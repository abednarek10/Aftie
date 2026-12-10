import AftieCore
import AftieDesign
import AftieIngest
import Foundation
import Observation
import SwiftUI

/// Find my shows (DESIGN §2, ARCHITECTURE §3, M8): permissions, then an on-device scan of photos and
/// calendar, a batched catalog lookup, and a reveal that streams in. Nothing is kept until the user
/// taps "Keep all N" (or "Yes, keep it" on a question).
///
/// What leaves the phone: `/events/resolve` tuples (artist and/or venue name, city, day) and, for kept
/// shows, ordinary entry rows plus opaque photo cloud identifiers. No coordinates, times, counts,
/// calendar text or photos.
@MainActor
@Observable
final class FindMyShowsModel {
    enum Phase: Equatable {
        /// The primer ("YOU'VE BEEN TO MORE SHOWS THAN YOU REMEMBER.").
        case primer
        /// System prompts are up.
        case asking
        case scanning
        case done
        /// Photos and calendar both off: nothing to read.
        case declined
    }

    private(set) var phase: Phase = .primer
    private(set) var board: RevealBoard<CatalogEventDTO>
    private(set) var photoAccess: PhotoAccess = .notDetermined
    private(set) var calendarAccess: CalendarAccess = .notDetermined
    private(set) var window: ScanWindow
    /// Bumped per streamed batch (the arrival haptic, throttled by batching).
    private(set) var arrivals = 0
    private(set) var keptCount = 0

    let store: ShowStore
    let env: ScanEnvironment
    private let backend: Backend
    private let now: () -> Date
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init(store: ShowStore, env: ScanEnvironment, backend: Backend, now: @escaping () -> Date = { .now }) {
        self.store = store
        self.env = env
        self.backend = backend
        self.now = now
        let today = now()
        board = RevealBoard(today: ShowDay(today))
        window = ScanWindow.make(now: today, hasPlus: env.entitlements.hasAftiePlus)
    }

    var isWorking: Bool { phase == .asking || phase == .scanning }

    /// What the counter says.
    var counter: String { Copy.Reveal.counter(board.found, calendarOnly: board.calendarOnly || !photoAccess.canRead) }

    var kicker: String { photoAccess.canRead || phase == .asking ? Copy.Reveal.scanning : Copy.Reveal.scanningCalendar }

    // MARK: - Run

    /// "Find my shows" (or "Scan photos and calendar again"). A permission is only ever requested while
    /// it is undetermined: a declined one is never asked for again (DESIGN §2.1).
    func start() async {
        guard phase == .primer || phase == .done || phase == .declined else { return }
        store.track("onboarding_scan_started")
        phase = .asking
        if env.photos.access() == .notDetermined {
            let answer = await env.photos.requestAccess()
            store.track("permission_photos", ["state": answer.rawValue])
        }
        photoAccess = env.photos.access()
        if env.calendar.access() == .notDetermined {
            let answer = await env.calendar.requestAccess()
            store.track("permission_calendar", ["state": answer.rawValue])
        }
        calendarAccess = env.calendar.access()
        guard photoAccess.canRead || calendarAccess.canRead else {
            phase = .declined
            return
        }
        await scan()
    }

    /// Runs (or re-runs, after "Pick photos") the scan with the permissions as they are now.
    func scan() async {
        phase = .scanning
        board = RevealBoard(today: ShowDay(now()))
        window = ScanWindow.make(now: now(), hasPlus: env.entitlements.hasAftiePlus)
        let window = self.window
        let gazetteer = await Task.detached(priority: .userInitiated) { VenueGazetteer.bundled }.value

        var candidates: [IngestCandidate] = []
        if photoAccess.canRead {
            let range = window.photoRange(now: now())
            let metas = await env.photos.metas(from: range.from, to: range.to)
            candidates += await Task.detached(priority: .userInitiated) {
                PhotoClusterer.candidates(from: PhotoClusterer.nights(metas), gazetteer: gazetteer)
            }.value
        }
        if calendarAccess.canRead {
            let events = await env.calendar.events(in: window)
            let known = store.knownArtistNames()
            candidates += await Task.detached(priority: .userInitiated) {
                CalendarClassifier.candidates(events, gazetteer: gazetteer, knownArtists: known)
            }.value
        }

        let backend = self.backend
        let resolver = CandidateResolver<CatalogEventDTO>(existing: store.existingShows(), dismissed: store.dismissedSuggestionKeys(),
                                                          lookup: { try await backend.resolve($0) })
        await resolver.resolve(candidates) { [weak self] batch in
            await self?.absorb(batch)
        }
        phase = .done
        store.track("onboarding_scan_found", ["count": IngestAnalytics.bucket(board.found)])
    }

    private func absorb(_ batch: [ResolvedCandidate<CatalogEventDTO>]) {
        withAnimation(Motion.deal) {
            board.absorb(batch, describe: Self.describe)
        }
        arrivals += 1
    }

    nonisolated static func describe(_ e: CatalogEventDTO) -> (title: String, venue: String?, city: String?, day: ShowDay, endDay: ShowDay?) {
        (e.title, e.venue?.name, e.venue?.city, e.startsOn, e.endsOn)
    }

    // MARK: - Choices

    func toggle(_ id: UUID) { board.toggle(id) }

    func confirm(_ id: UUID) { board.confirm(id) }

    /// "Not a show": gone, and never suggested again.
    func dismiss(_ id: UUID) {
        if let key = board.dismiss(id) { store.dismissSuggestion(key: key) }
    }

    /// "Keep all N": one save. Returns how many shows were added.
    @discardableResult
    func keepAll() async -> Int {
        let cards = board.keptCards
        let photoIDs = cards.flatMap { ShowStore.evenlySpaced($0.resolved.candidate.assetIDs, count: ShowStore.photosPerShow) }
        let cloud = await env.photos.cloudIdentifiers(for: photoIDs)
        let shows = cards.map { card in
            let c = card.resolved.candidate
            return ShowStore.KeptShow(match: card.resolved.match?.event, title: card.title, venue: card.venue, city: card.city,
                                      day: card.day, endDay: card.endDay, source: c.sources.contains(.photos) ? .photos : .calendar,
                                      photoIDs: c.assetIDs)
        }
        let added = (try? store.keepScanned(shows, cloudIdentifiers: cloud)) ?? []
        keptCount = added.count
        return added.count
    }

    /// "Some photos": let the user share a night's photos, then look again.
    func pickMorePhotos() async {
        await env.photos.pickMorePhotos()
        photoAccess = env.photos.access()
        await scan()
    }
}
