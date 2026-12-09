import Foundation

/// The launch budget's three marks (ARCHITECTURE §2.1): process start → first frame → interactive,
/// plus every piece of guarded work that ran before the first frame (the target is none).
public struct LaunchTimeline: Equatable, Sendable {
    public let processStart: Date?
    public private(set) var firstFrame: Date?
    public private(set) var interactive: Date?
    /// Names of guarded work (Supabase client, sync, widget publish, ...) that ran before the first frame.
    public private(set) var preFirstFrameWork: [String] = []

    public init(processStart: Date?) {
        self.processStart = processStart
    }

    public mutating func markFirstFrame(at date: Date) {
        if firstFrame == nil { firstFrame = date }
    }

    /// Interactive implies a frame was drawn, so it also closes the pre-first-frame window.
    public mutating func markInteractive(at date: Date) {
        markFirstFrame(at: date)
        if interactive == nil { interactive = date }
    }

    public mutating func note(work name: String) {
        if firstFrame == nil { preFirstFrameWork.append(name) }
    }

    public var firstFrameMs: Int? { Self.ms(from: processStart, to: firstFrame) }
    public var interactiveMs: Int? { Self.ms(from: processStart, to: interactive) }

    /// "firstFrameMs=212;interactiveMs=260;preFirstFrameTasks=0;work=" (read by LaunchTests).
    public var summary: String {
        [
            "firstFrameMs=\(firstFrameMs.map(String.init) ?? "-")",
            "interactiveMs=\(interactiveMs.map(String.init) ?? "-")",
            "preFirstFrameTasks=\(preFirstFrameWork.count)",
            "work=\(preFirstFrameWork.joined(separator: ","))",
        ].joined(separator: ";")
    }

    public static func parse(_ summary: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in summary.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    static func ms(from a: Date?, to b: Date?) -> Int? {
        guard let a, let b else { return nil }
        return max(0, Int((b.timeIntervalSince(a) * 1000).rounded()))
    }
}
