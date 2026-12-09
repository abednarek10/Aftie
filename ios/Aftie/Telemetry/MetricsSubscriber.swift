import AftieCore
import Foundation
import MetricKit
import UIKit

/// Crash and field-performance telemetry from Apple's MetricKit only: no third-party SDK and no
/// user id (ARCHITECTURE §7.4). Registered after the first frame.
///
/// - Diagnostics (crash, hang, CPU, disk) → one `DiagnosticRow` each, with the call-stack tree
///   (addresses and binary UUIDs only) and a stable signature for grouping.
/// - Daily metrics → one `kind: "launch"` row with bucketed time-to-first-draw, hang time and
///   exit counts (crash-free rate is aggregated server-side from these).
///
/// Rows go through the outbox into `client_diagnostics`, which has no user id column.
final class MetricsSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    /// Called on an arbitrary queue with rows ready to file.
    var onRows: (@Sendable ([DiagnosticRow]) -> Void)?
    private var registered = false

    /// Payload cap: `client_diagnostics.payload` must stay under 16KB.
    static let maxCallStackBytes = 12_000

    @MainActor
    func register() {
        guard !registered else { return }
        registered = true
        LaunchClock.shared.noteWork("metrickit.register")
        MXMetricManager.shared.add(self)
    }

    deinit {
        if registered { MXMetricManager.shared.remove(self) }
    }

    // MARK: - MXMetricManagerSubscriber

    func didReceive(_ payloads: [MXMetricPayload]) {
        let context = Self.context()
        deliver(payloads.compactMap { Self.dailyRow($0, context: context) })
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let context = Self.context()
        deliver(payloads.flatMap { Self.diagnosticRows($0, context: context) })
    }

    private func deliver(_ rows: [DiagnosticRow]) {
        guard !rows.isEmpty else { return }
        onRows?(rows)
    }

    // MARK: - Shaping

    struct Context: Sendable {
        let appVersion: String
        let osVersion: String
        let deviceClass: String
    }

    static func context(bundle: Bundle = .main, processInfo: ProcessInfo = .processInfo) -> Context {
        Context(
            appVersion: DeviceInfo.appVersion(
                short: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ),
            osVersion: DeviceInfo.osVersion(processInfo.operatingSystemVersion),
            deviceClass: DeviceInfo.deviceClass(model: Self.hardwareModel())
        )
    }

    /// "iPhone13,2" (a model class, not a unique id). The simulator reports its host's model.
    static func hardwareModel() -> String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func dailyRow(_ payload: MXMetricPayload, context: Context) -> DiagnosticRow? {
        var fields: [String: String] = [:]
        if let launch = payload.applicationLaunchMetrics {
            fields.merge(LaunchHistogram.summarize(buckets(launch.histogrammedTimeToFirstDraw))) { $1 }
        }
        if let responsiveness = payload.applicationResponsivenessMetrics {
            let hangs = buckets(responsiveness.histogrammedApplicationHangTime)
            let total = hangs.reduce(0) { $0 + $1.count }
            if total > 0 {
                fields["hang_count"] = String(total)
                if let p90 = LaunchHistogram.percentile(0.9, of: hangs) { fields["hang_p90_ms"] = String(Int(p90.rounded())) }
            }
        }
        if let exits = payload.applicationExitMetrics {
            let fg = exits.foregroundExitData
            let bg = exits.backgroundExitData
            let counts = ExitCounts(
                normal: fg.cumulativeNormalAppExitCount + bg.cumulativeNormalAppExitCount,
                crash: fg.cumulativeBadAccessExitCount + fg.cumulativeIllegalInstructionExitCount
                    + bg.cumulativeBadAccessExitCount + bg.cumulativeIllegalInstructionExitCount,
                abnormal: fg.cumulativeAbnormalExitCount + bg.cumulativeAbnormalExitCount,
                watchdog: fg.cumulativeAppWatchdogExitCount + bg.cumulativeAppWatchdogExitCount,
                memoryLimit: fg.cumulativeMemoryResourceLimitExitCount + bg.cumulativeMemoryResourceLimitExitCount,
                other: bg.cumulativeMemoryPressureExitCount + bg.cumulativeCPUResourceLimitExitCount
                    + bg.cumulativeSuspendedWithLockedFileExitCount + bg.cumulativeBackgroundTaskAssertionTimeoutExitCount
            )
            fields.merge(counts.payload) { $1 }
        }
        guard !fields.isEmpty else { return nil }
        return DiagnosticRow(appVersion: context.appVersion, osVersion: context.osVersion, deviceClass: context.deviceClass,
                             kind: "launch", signature: nil, payload: fields)
    }

    static func diagnosticRows(_ payload: MXDiagnosticPayload, context: Context) -> [DiagnosticRow] {
        var rows: [DiagnosticRow] = []
        for d in payload.crashDiagnostics ?? [] {
            var extra: [String: String] = [:]
            extra["exception_type"] = d.exceptionType?.stringValue
            extra["exception_code"] = d.exceptionCode?.stringValue
            extra["signal"] = d.signal?.stringValue
            extra["termination_reason"] = d.terminationReason.map { String($0.prefix(200)) }
            rows.append(row(kind: "crash", exception: d.exceptionType?.stringValue, diagnostic: d, tree: d.callStackTree,
                            extra: extra, context: context))
        }
        for d in payload.hangDiagnostics ?? [] {
            let ms = Int(d.hangDuration.converted(to: .milliseconds).value.rounded())
            rows.append(row(kind: "hang", exception: nil, diagnostic: d, tree: d.callStackTree,
                            extra: ["hang_ms": String(ms)], context: context))
        }
        for d in payload.cpuExceptionDiagnostics ?? [] {
            let cpu = Int(d.totalCPUTime.converted(to: .seconds).value.rounded())
            rows.append(row(kind: "cpu", exception: nil, diagnostic: d, tree: d.callStackTree,
                            extra: ["cpu_s": String(cpu)], context: context))
        }
        for d in payload.diskWriteExceptionDiagnostics ?? [] {
            let mb = Int(d.totalWritesCaused.converted(to: .megabytes).value.rounded())
            rows.append(row(kind: "disk", exception: nil, diagnostic: d, tree: d.callStackTree,
                            extra: ["writes_mb": String(mb)], context: context))
        }
        return rows
    }

    private static func row(kind: String, exception: String?, diagnostic: MXDiagnostic, tree: MXCallStackTree,
                            extra: [String: String], context: Context) -> DiagnosticRow {
        let json = tree.jsonRepresentation()
        var payload = extra
        payload["build"] = diagnostic.metaData.applicationBuildVersion
        if json.count <= maxCallStackBytes, let text = String(data: json, encoding: .utf8) {
            payload["call_stack_tree"] = text
        } else {
            payload["call_stack_truncated"] = "1"
        }
        return DiagnosticRow(
            appVersion: context.appVersion,
            osVersion: DeviceInfo.osVersion(from: diagnostic.metaData.osVersion),
            deviceClass: DeviceInfo.deviceClass(model: diagnostic.metaData.deviceType),
            kind: kind,
            signature: DiagnosticSignature.make(kind: kind, exception: exception, callStackTreeJSON: json),
            payload: payload
        )
    }

    private static func buckets(_ histogram: MXHistogram<UnitDuration>) -> [LaunchHistogram.Bucket] {
        histogram.bucketEnumerator.allObjects.compactMap { $0 as? MXHistogramBucket<UnitDuration> }.map {
            LaunchHistogram.Bucket(
                startMs: $0.bucketStart.converted(to: .milliseconds).value,
                endMs: $0.bucketEnd.converted(to: .milliseconds).value,
                count: $0.bucketCount
            )
        }
    }
}
