import Foundation

// Pure shaping of MetricKit data into the privacy-minimal rows we file in `client_diagnostics`
// (no user id, enum-ish values only). The MetricKit glue lives in the app (Aftie/Telemetry).

/// Launch time-to-first-draw histogram → coarse buckets + a p90 estimate.
public enum LaunchHistogram {
    public struct Bucket: Equatable, Sendable {
        public let startMs: Double
        public let endMs: Double
        public let count: Int

        public init(startMs: Double, endMs: Double, count: Int) {
            self.startMs = startMs
            self.endMs = endMs
            self.count = count
        }
    }

    /// Coarse buckets against the 400ms budget (NORTH_STAR §8).
    public static let edges: [(key: String, upTo: Double)] = [
        ("launch_lt400", 400), ("launch_400_800", 800), ("launch_800_1600", 1600), ("launch_gte1600", .infinity),
    ]

    public static func summarize(_ buckets: [Bucket]) -> [String: String] {
        let total = buckets.reduce(0) { $0 + $1.count }
        guard total > 0 else { return [:] }
        var counts = Dictionary(uniqueKeysWithValues: edges.map { ($0.key, 0) })
        for b in buckets where b.count > 0 {
            let mid = (b.startMs + b.endMs) / 2
            let key = edges.first { mid < $0.upTo }?.key ?? edges[edges.count - 1].key
            counts[key, default: 0] += b.count
        }
        var out = counts.mapValues(String.init)
        out["launch_count"] = String(total)
        if let p90 = percentile(0.9, of: buckets) { out["launch_p90_ms"] = String(Int(p90.rounded())) }
        return out
    }

    /// Upper edge of the bucket holding the `q` quantile (conservative).
    public static func percentile(_ q: Double, of buckets: [Bucket]) -> Double? {
        let sorted = buckets.filter { $0.count > 0 }.sorted { $0.startMs < $1.startMs }
        let total = sorted.reduce(0) { $0 + $1.count }
        guard total > 0 else { return nil }
        let target = Double(total) * q
        var seen = 0
        for b in sorted {
            seen += b.count
            if Double(seen) >= target { return b.endMs }
        }
        return sorted.last?.endMs
    }
}

/// App exit counts from `MXAppExitMetric`. Crash-free = 1 − (crash + abnormal + watchdog + memory) / all.
public struct ExitCounts: Equatable, Sendable {
    public var normal: Int
    public var crash: Int
    public var abnormal: Int
    public var watchdog: Int
    public var memoryLimit: Int
    public var other: Int

    public init(normal: Int = 0, crash: Int = 0, abnormal: Int = 0, watchdog: Int = 0, memoryLimit: Int = 0, other: Int = 0) {
        self.normal = normal
        self.crash = crash
        self.abnormal = abnormal
        self.watchdog = watchdog
        self.memoryLimit = memoryLimit
        self.other = other
    }

    public var total: Int { normal + crash + abnormal + watchdog + memoryLimit + other }
    public var bad: Int { crash + abnormal + watchdog + memoryLimit }

    public var crashFreeRate: Double? {
        total == 0 ? nil : 1 - Double(bad) / Double(total)
    }

    public var payload: [String: String] {
        var p = [
            "exit_normal": String(normal), "exit_crash": String(crash), "exit_abnormal": String(abnormal),
            "exit_watchdog": String(watchdog), "exit_memory": String(memoryLimit), "exit_other": String(other),
        ]
        if let rate = crashFreeRate { p["crash_free"] = String(format: "%.4f", rate) }
        return p
    }
}

/// A stable fingerprint for a crash/hang so the same bug groups together. Built from the
/// diagnostic kind, the exception, and the top frames of the attributed thread
/// (binary name + offset only: no symbols, no user data). At most 200 characters.
public enum DiagnosticSignature {
    public static let maxLength = 200
    public static let maxFrames = 4

    public static func make(kind: String, exception: String?, callStackTreeJSON: Data?) -> String {
        var parts = [kind, exception ?? "-"]
        if let json = callStackTreeJSON { parts.append(topFrames(json).joined(separator: ">")) }
        return String(parts.joined(separator: "|").prefix(maxLength))
    }

    static func topFrames(_ json: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]], !stacks.isEmpty else { return [] }
        let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks[0]
        var frame = (stack["callStackRootFrames"] as? [[String: Any]])?.first
        var out: [String] = []
        while let f = frame, out.count < maxFrames {
            let binary = (f["binaryName"] as? String) ?? "?"
            let offset = (f["offsetIntoBinaryTextSegment"] as? NSNumber)?.int64Value ?? 0
            out.append("\(binary)+0x\(String(offset, radix: 16))")
            frame = (f["subFrames"] as? [[String: Any]])?.first
        }
        return out
    }
}

/// Values for `client_diagnostics` columns, shaped to pass its CHECK constraints.
public enum DeviceInfo {
    /// "0.1.0 (1)". Falls back to "0" when the bundle values aren't numeric.
    public static func appVersion(short: String?, build: String?) -> String {
        let s = short.flatMap { $0.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil ? $0 : nil } ?? "0"
        guard let b = build, b.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil else { return s }
        return "\(s) (\(b))"
    }

    /// The first "17.5.1"-style version in a string such as MetricKit's "iPhone OS 17.5.1 (21F90)".
    public static func osVersion(from string: String) -> String {
        guard let r = string.range(of: #"[0-9]+(\.[0-9]+){0,2}"#, options: .regularExpression) else { return "0" }
        return String(string[r])
    }

    public static func osVersion(_ v: OperatingSystemVersion) -> String {
        "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// "iPhone13,2" → "iphone". One of iphone, ipad, mac, other.
    public static func deviceClass(model: String) -> String {
        let m = model.lowercased()
        if m.hasPrefix("iphone") { return "iphone" }
        if m.hasPrefix("ipad") { return "ipad" }
        if m.hasPrefix("mac") || m.hasPrefix("arm64") || m.hasPrefix("x86") { return "mac" }
        return "other"
    }
}
