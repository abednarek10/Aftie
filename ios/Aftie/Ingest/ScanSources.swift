import AftieCore
import AftieIngest
import EventKit
import Foundation
import Photos
import PhotosUI
import UIKit

/// Photos permission, in the app's words. `limited` is "Some photos".
enum PhotoAccess: String, Sendable {
    case notDetermined, full, limited, denied

    var canRead: Bool { self == .full || self == .limited }
}

enum CalendarAccess: String, Sendable {
    case notDetermined, full, denied

    var canRead: Bool { self == .full }
}

/// The photo library, read for when and where only (CAPABILITIES #3). Behind a protocol so CI, which
/// has no photo library, runs the flow with a seeded fixture.
protocol PhotoSource: Sendable {
    func access() -> PhotoAccess
    /// Shows the system prompt. Callers only ask while `access()` is `.notDetermined`: a declined
    /// permission is never asked for again (DESIGN §2.1).
    func requestAccess() async -> PhotoAccess
    /// Creation date, location and media type of every asset in the range. Never pixels.
    func metas(from: Date, to: Date) async -> [PhotoMeta]
    /// `PHCloudIdentifier` strings for local identifiers (missing when an asset isn't in iCloud Photos).
    func cloudIdentifiers(for localIDs: [String]) async -> [String: String]
    /// With "Some photos", let the user add a night's photos to what Aftie can see (no new permission).
    @MainActor func pickMorePhotos() async
}

protocol CalendarSource: Sendable {
    func access() -> CalendarAccess
    func requestAccess() async -> CalendarAccess
    /// Title, location, start, end and all-day of every event in the window. Notes are never read.
    func events(in window: ScanWindow) async -> [CalendarEventMeta]
}

/// Aftie Plus (DECISIONS D1). A stub until StoreKit arrives: the free scan covers the last 12 months,
/// Plus goes back through the whole library.
protocol Entitlements: Sendable {
    var hasAftiePlus: Bool { get }
}

struct StubEntitlements: Entitlements {
    var hasAftiePlus: Bool
}

/// What Find my shows reads from.
struct ScanEnvironment: Sendable {
    var photos: PhotoSource
    var calendar: CalendarSource
    var entitlements: Entitlements

    /// The real thing. Building it touches no framework; the first call does.
    static func device(plus: Bool = false) -> ScanEnvironment {
        ScanEnvironment(photos: PhotoKitSource(), calendar: EventKitSource(), entitlements: StubEntitlements(hasAftiePlus: plus))
    }
}

// MARK: - PhotoKit

final class PhotoKitSource: PhotoSource, @unchecked Sendable {
    func access() -> PhotoAccess { Self.map(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func requestAccess() async -> PhotoAccess {
        Self.map(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    static func map(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func metas(from: Date, to: Date) async -> [PhotoMeta] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", from as NSDate, to as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            options.includeAssetSourceTypes = [.typeUserLibrary]
            let result = PHAsset.fetchAssets(with: options)
            var out: [PhotoMeta] = []
            out.reserveCapacity(result.count)
            for i in 0..<result.count {
                let asset = result.object(at: i)
                guard let date = asset.creationDate, asset.mediaType == .image || asset.mediaType == .video else { continue }
                let c = asset.location?.coordinate
                out.append(PhotoMeta(id: asset.localIdentifier, takenAt: date, lat: c?.latitude, lng: c?.longitude,
                                     isVideo: asset.mediaType == .video))
            }
            return out
        }.value
    }

    func cloudIdentifiers(for localIDs: [String]) async -> [String: String] {
        guard !localIDs.isEmpty else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            var out: [String: String] = [:]
            for (local, result) in PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: localIDs) {
                if case let .success(cloud) = result { out[local] = cloud.stringValue }
            }
            return out
        }.value
    }

    @MainActor
    func pickMorePhotos() async {
        guard let presenter = UIApplication.shared.topViewController else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter) { _ in done.resume() }
        }
    }
}

// MARK: - EventKit

final class EventKitSource: CalendarSource, @unchecked Sendable {
    private let lock = NSLock()
    private var cached: EKEventStore?

    /// Created on first use, never at launch.
    private var store: EKEventStore {
        lock.withLock {
            if let cached { return cached }
            let s = EKEventStore()
            cached = s
            return s
        }
    }

    func access() -> CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .full
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> CalendarAccess {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        return granted ? .full : .denied
    }

    func events(in window: ScanWindow) async -> [CalendarEventMeta] {
        let store = self.store
        return await Task.detached(priority: .userInitiated) {
            var out: [CalendarEventMeta] = []
            for chunk in window.yearlyChunks() {
                let predicate = store.predicateForEvents(withStart: chunk.from, end: chunk.to, calendars: nil)
                for e in store.events(matching: predicate) {
                    out.append(CalendarEventMeta(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "", location: e.location,
                                                 start: e.startDate, end: e.endDate, isAllDay: e.isAllDay))
                }
            }
            return out
        }.value
    }
}

extension UIApplication {
    /// The view controller on top, for UIKit-only presenters (the limited-library picker).
    var topViewController: UIViewController? {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
