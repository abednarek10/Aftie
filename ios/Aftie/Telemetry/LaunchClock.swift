import AftieCore
import Darwin
import Foundation
import os

/// Measures the launch path (ARCHITECTURE §2.1): process start (from the kernel), first frame
/// (`RootView.task`) and interactive (Home or Sign in appeared, plus one runloop turn).
///
/// Heavy services call `noteWork(_:)`; anything noted before the first frame is a budget
/// violation that `AftieUITests/LaunchTests` fails on. Release builds only emit signposts.
final class LaunchClock: @unchecked Sendable {
    static let shared = LaunchClock()

    private let lock = NSLock()
    private var timeline: LaunchTimeline
    private let signposter = OSSignposter(subsystem: "com.aftie.app", category: "launch")

    init(processStart: Date? = LaunchClock.processStartTime()) {
        timeline = LaunchTimeline(processStart: processStart)
    }

    var snapshot: LaunchTimeline {
        lock.withLock { timeline }
    }

    func markFirstFrame(at date: Date = .now) {
        lock.withLock { timeline.markFirstFrame(at: date) }
        signposter.emitEvent("firstFrame")
    }

    func markInteractive(at date: Date = .now) {
        lock.withLock { timeline.markInteractive(at: date) }
        signposter.emitEvent("interactive")
    }

    /// Record that a guarded, potentially heavy piece of work ran. Counted only before the first frame.
    func noteWork(_ name: StaticString) {
        let label = "\(name)"
        lock.withLock { timeline.note(work: label) }
    }

    /// Wraps work in a signpost interval so Instruments and MetricKit can see it.
    func measure<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return try work()
    }

    /// The process start time from the kernel (`kp_proc.p_starttime`).
    static func processStartTime() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
        let tv = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }
}
