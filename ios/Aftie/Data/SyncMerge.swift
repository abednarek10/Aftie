import AftieCore
import Foundation
import SwiftData

/// What one merge did. Value type, so it crosses from `BackgroundStore` to the main actor.
struct MergeReport: Sendable, Equatable {
    var upserted = 0
    var deleted = 0
    /// Entries (or fields) left alone because a local change is still waiting to be pushed.
    var keptLocal = 0

    var changedAnything: Bool { upserted + deleted > 0 }

    static func + (a: MergeReport, b: MergeReport) -> MergeReport {
        MergeReport(upserted: a.upserted + b.upserted, deleted: a.deleted + b.deleted, keptLocal: a.keptLocal + b.keptLocal)
    }
}

/// Applies a `pull_changes` page to a context (ARCHITECTURE §5.2–5.3). One code path, whichever
/// context runs it: the main context for small pages, `BackgroundStore` for big ones.
///
/// Rules:
/// - The server is the source of truth, except for local changes still in the outbox: a field with
///   a pending patch is never overwritten (dirty fields, not dirty rows), and an entry with a pending
///   insert or delete is left alone entirely.
/// - Tombstones delete, unless the entry has a pending local edit: that edit will come back from the
///   server as `conflict: gone` and be re-sent as an insert (a memory is never lost silently).
/// - Same show added on two devices: the server keeps one row; the local duplicate folds into it.
/// - `sweepKeeping` (full pull only): local entries absent from the server and not dirty were deleted
///   elsewhere (the resync path, and the first sync after an update).
enum SyncMerge {
    /// Entry id → fields with a pending local change ("*" for the whole row).
    static func dirtyFields(in context: ModelContext) -> [UUID: Set<String>] {
        let pending = (try? context.fetch(FetchDescriptor<PendingMutation>(predicate: #Predicate { $0.entryID != nil }))) ?? []
        var out: [UUID: Set<String>] = [:]
        for m in pending {
            guard let id = m.entryID, let fields = m.dirtyFields else { continue }
            out[id, default: []].formUnion(fields)
        }
        return out
    }

    @discardableResult
    static func apply(_ page: ChangeSet, in context: ModelContext, cursor: Int64? = nil, sweepKeeping: Set<UUID>? = nil) throws -> MergeReport {
        var report = MergeReport()
        let dirty = dirtyFields(in: context)
        let lookup = MergeLookup(context, page: page)

        for v in page.venues { context.upsert(v, lookup: lookup) }
        for a in page.artists { context.upsert(a, lookup: lookup) }
        for e in page.events { context.upsert(e, lookup: lookup) }

        var tombVersion: [UUID: Int64] = [:]
        for t in page.tombstones where t.entity == "entry" { tombVersion[t.rowID] = max(tombVersion[t.rowID] ?? 0, t.rowVersion) }

        for row in page.entries {
            if let tv = tombVersion[row.id], tv > row.rowVersion { continue } // deleted later in this same page
            let d = dirty[row.id] ?? []
            if d.contains("*") {
                report.keptLocal += 1
                continue
            }
            guard let event = lookup.events[row.eventID] ?? context.liveEvent(id: row.eventID) else { continue }

            // Same show added on two devices: the server kept one row. Fold our duplicate into it,
            // unless ours is still waiting to be pushed (then the server folds it and we see it next pull).
            if let dup = lookup.entriesByEvent[event.id], dup.id != row.id {
                if (dirty[dup.id] ?? []).isEmpty {
                    lookup.remove(dup)
                    context.delete(dup)
                    report.deleted += 1
                } else {
                    report.keptLocal += 1
                    continue
                }
            }

            let entry: Entry
            if let existing = lookup.entries[row.id] {
                entry = existing
            } else {
                entry = Entry(id: row.id, userID: row.userID, event: event, status: row.status)
                context.insert(entry)
                lookup.add(entry)
            }
            if !d.isEmpty { report.keptLocal += 1 }
            if !d.contains(EntryField.eventID.rawValue) { entry.event = event }
            if !d.contains(EntryField.status.rawValue) { entry.status = row.status }
            if !d.contains(EntryField.rating.rawValue) { entry.rating = row.rating }
            if !d.contains(EntryField.caption.rawValue) { entry.caption = row.caption }
            if !d.contains(EntryField.isPrivate.rawValue) { entry.isPrivate = row.isPrivate }
            if !d.contains(EntryField.setsSeen.rawValue) { entry.setsSeen = row.setsSeen }
            if let c = row.createdAt { entry.createdAt = c }
            if let u = row.updatedAt { entry.updatedAt = u }
            if let via = row.addedVia { entry.addedViaRaw = via }
            entry.rowVersion = max(entry.rowVersion, row.rowVersion)
            entry.syncDenormalizedDates()
            report.upserted += 1
        }

        for t in page.tombstones {
            switch t.entity {
            case "entry":
                guard let e = lookup.entries[t.rowID], e.rowVersion < t.rowVersion else { continue }
                if dirty[e.id]?.isEmpty == false {
                    report.keptLocal += 1 // a pending edit resurrects it on push
                    continue
                }
                lookup.remove(e)
                context.delete(e)
                report.deleted += 1
            case "event":
                // A private (manual) event deleted elsewhere. Its entries have their own tombstones.
                guard let ev = context.liveEvent(id: t.rowID), lookup.entriesByEvent[ev.id] == nil else { continue }
                context.delete(ev)
            default:
                continue // catalog rows the user doesn't own, follows and photos: not mirrored yet
            }
        }

        if let keep = sweepKeeping {
            for e in Array(lookup.entries.values) where !keep.contains(e.id) && (dirty[e.id] ?? []).isEmpty {
                context.delete(e)
                report.deleted += 1
            }
        }

        if let cursor { setCursor(cursor, in: context) }
        try context.save()
        return report
    }

    static func cursor(in context: ModelContext) -> Int64 {
        context.first(#Predicate<SyncCursor> { $0.key == "main" })?.since ?? 0
    }

    static func setCursor(_ value: Int64, in context: ModelContext) {
        if let c = context.first(#Predicate<SyncCursor> { $0.key == "main" }) {
            c.since = value
        } else {
            context.insert(SyncCursor(key: SyncCursor.main, since: value))
        }
    }
}
