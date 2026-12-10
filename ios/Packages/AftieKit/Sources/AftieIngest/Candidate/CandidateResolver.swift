import AftieCore
import Foundation

/// Turns raw candidates into scored ones (ARCHITECTURE §3.2):
///   1. local dedupe: merge nights within the batch, drop dismissed nights, hide what's already archived;
///   2. tuple resolve: `POST events/resolve` with at most 25 tuples per call and 2 calls in flight,
///      newest nights first so the reveal fills from the top;
///   3. score and disposition.
///
/// The network is a closure (`lookup`), so tests and the app's FakeBackend plug in without a server.
/// Nothing but `IngestCandidate.tuple` (artist and/or venue, city, vendor venue id, day) is passed to it.
public struct CandidateResolver<Event: Sendable>: Sendable {
    /// One answer per tuple, in order. `nil` for a tuple means "not looked up" (the server ran out of
    /// time for it); an empty array means "the catalog has nothing for that night".
    public typealias Lookup = @Sendable ([ResolveTuple]) async throws -> [[CatalogMatch<Event>]?]

    public var existing: [ExistingShow]
    public var dismissed: Set<String>
    public var lookup: Lookup
    public var batchSize: Int
    public var maxInFlight: Int

    /// The server's per-call limit (`/resolve` answers 400 above it).
    public static var maxBatch: Int { 25 }
    /// A resolved candidate whose catalog answer was empty loses this much: the catalog not knowing a
    /// show that night is evidence against it (dinner near a venue).
    public static var noCatalogPenalty: Double { 0.15 }

    public init(existing: [ExistingShow] = [], dismissed: Set<String> = [], batchSize: Int = 25, maxInFlight: Int = 2,
                lookup: @escaping Lookup) {
        self.existing = existing
        self.dismissed = dismissed
        self.lookup = lookup
        self.batchSize = min(max(1, batchSize), Self.maxBatch)
        self.maxInFlight = max(1, maxInFlight)
    }

    /// Step 1, no network. `toResolve` is sorted newest night first.
    public func prepare(_ raw: [IngestCandidate]) -> (toResolve: [IngestCandidate], settled: [ResolvedCandidate<Event>]) {
        var toResolve: [IngestCandidate] = []
        var settled: [ResolvedCandidate<Event>] = []
        for c in Deduper.merge(raw) {
            if dismissed.contains(Deduper.dismissalKey(c)) { continue }
            if let dup = Deduper.duplicate(of: c, in: existing) {
                settled.append(ResolvedCandidate(candidate: c, match: nil, confidence: 1, disposition: .duplicateOfEntry(dup.entryID)))
                continue
            }
            guard c.tuple.isResolvable else { continue }
            toResolve.append(c)
        }
        toResolve.sort { $0.day > $1.day }
        return (toResolve, settled)
    }

    /// Steps 1–3. `onBatch` is called once per finished batch (and once for what dedupe settled), as
    /// soon as it is ready, so the reveal can stream.
    public func resolve(_ raw: [IngestCandidate], onBatch: @escaping @Sendable ([ResolvedCandidate<Event>]) async -> Void) async {
        let (toResolve, settled) = prepare(raw)
        if !settled.isEmpty { await onBatch(settled) }
        var batches: [[IngestCandidate]] = []
        var start = 0
        while start < toResolve.count {
            let end = min(start + batchSize, toResolve.count)
            batches.append(Array(toResolve[start..<end]))
            start = end
        }
        let resolver = self
        await withTaskGroup(of: [ResolvedCandidate<Event>].self) { group in
            var pending = batches.makeIterator()
            for _ in 0..<maxInFlight {
                guard let batch = pending.next() else { break }
                group.addTask { await resolver.run(batch) }
            }
            while let done = await group.next() {
                await onBatch(done)
                if let batch = pending.next() {
                    group.addTask { await resolver.run(batch) }
                }
            }
        }
    }

    /// Everything at once (tests, small inputs).
    public func resolveAll(_ raw: [IngestCandidate]) async -> [ResolvedCandidate<Event>] {
        let sink = Sink<Event>()
        await resolve(raw) { await sink.add($0) }
        return await sink.items
    }

    func run(_ batch: [IngestCandidate]) async -> [ResolvedCandidate<Event>] {
        let tuples = batch.map(\.tuple)
        do {
            let answers = try await lookup(tuples)
            return batch.enumerated().map { i, c in score(c, matches: i < answers.count ? answers[i] : nil) }
        } catch {
            return batch.map { score($0, matches: nil) }
        }
    }

    /// Step 3. `matches` nil means the lookup didn't happen (offline): the candidate is kept on its own
    /// evidence and finishes later.
    public func score(_ c: IngestCandidate, matches: [CatalogMatch<Event>]?) -> ResolvedCandidate<Event> {
        let sources = Set(c.sources).count
        let hasVenueAndDay = c.venueName != nil
        guard let matches else {
            let conf = Confidence.confidence(extraction: c.extraction, match: 1, independentSources: sources)
            return ResolvedCandidate(candidate: c, match: nil, confidence: conf,
                                     disposition: Confidence.disposition(confidence: conf, hasMatch: false, hasVenueAndDay: hasVenueAndDay),
                                     unresolved: true)
        }
        let ranked = matches.sorted { $0.score > $1.score }
        let archived = Set(existing.compactMap(\.eventKey))
        if let hit = ranked.first(where: { archived.contains($0.eventKey) }), hit.score >= Confidence.thresholds.autoCheck,
           let entry = existing.first(where: { $0.eventKey == hit.eventKey }) {
            return ResolvedCandidate(candidate: c, match: hit, confidence: 1, disposition: .duplicateOfEntry(entry.entryID))
        }
        guard let best = ranked.first else {
            let conf = max(0, Confidence.confidence(extraction: c.extraction, match: 1, independentSources: sources) - Self.noCatalogPenalty)
            return ResolvedCandidate(candidate: c, match: nil, confidence: conf,
                                     disposition: Confidence.disposition(confidence: conf, hasMatch: false, hasVenueAndDay: hasVenueAndDay))
        }
        // The catalog lists exactly one show for this place and night: an independent confirmation.
        let uniqueNight = ranked.count == 1 && best.dateSim >= 1 && best.score >= 0.9
        let conf = Confidence.confidence(extraction: c.extraction, match: best.score, independentSources: sources + (uniqueNight ? 1 : 0))
        return ResolvedCandidate(candidate: c, match: best, alternatives: Array(ranked.dropFirst().prefix(3)), confidence: conf,
                                 disposition: Confidence.disposition(confidence: conf, hasMatch: true, hasVenueAndDay: hasVenueAndDay))
    }
}

/// Collects streamed batches.
actor Sink<Event: Sendable> {
    private(set) var items: [ResolvedCandidate<Event>] = []
    func add(_ batch: [ResolvedCandidate<Event>]) { items += batch }
}
