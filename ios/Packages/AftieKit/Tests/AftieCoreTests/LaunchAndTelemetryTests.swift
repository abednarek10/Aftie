import Foundation
import Testing
@testable import AftieCore

@Suite("Launch options")
struct LaunchOptionsTests {
    @Test func parsesUITestArguments() {
        let o = LaunchOptions(arguments: ["/path/Aftie"] + LaunchOptions.uiTestArguments)
        #expect(o == LaunchOptions(uiTesting: true, fakeBackend: true, seed: "returning"))
    }

    @Test func separateSeedValueAndDefaults() {
        #expect(LaunchOptions(arguments: ["app", "-seed", "empty"]).seed == "empty")
        #expect(LaunchOptions(arguments: ["app", "-seed", "-uiTesting"]) == LaunchOptions(uiTesting: true))
        #expect(LaunchOptions(arguments: ["app"]) == LaunchOptions())
        #expect(LaunchOptions(arguments: ["app", "-seed:"]).seed == nil)
    }

    @Test func scanFixturesAndTheEntitlementStub() {
        let o = LaunchOptions(arguments: ["app", "-seed:empty", "-scan:nights", "-permissions:denied", "-aftiePlus"])
        #expect(o == LaunchOptions(seed: "empty", scan: "nights", permissions: "denied", aftiePlus: true))
        #expect(LaunchOptions(arguments: ["app", "-scan:"]).scan == nil)
    }
}

@Suite("Launch timeline")
struct LaunchTimelineTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func countsOnlyWorkBeforeTheFirstFrame() {
        var t = LaunchTimeline(processStart: t0)
        t.note(work: "supabase.client")
        t.markFirstFrame(at: t0.addingTimeInterval(0.212))
        t.note(work: "sync")
        t.markInteractive(at: t0.addingTimeInterval(0.26))
        #expect(t.preFirstFrameWork == ["supabase.client"])
        #expect(t.firstFrameMs == 212)
        #expect(t.interactiveMs == 260)
        #expect(t.summary == "firstFrameMs=212;interactiveMs=260;preFirstFrameTasks=1;work=supabase.client")
    }

    @Test func marksAreFirstWriteWinsAndInteractiveClosesTheWindow() {
        var t = LaunchTimeline(processStart: t0)
        t.markInteractive(at: t0.addingTimeInterval(0.3))
        t.markFirstFrame(at: t0.addingTimeInterval(0.5))
        t.note(work: "late")
        #expect(t.firstFrameMs == 300)
        #expect(t.preFirstFrameWork.isEmpty)
    }

    @Test func summaryRoundTrips() {
        let t = LaunchTimeline(processStart: nil)
        let parsed = LaunchTimeline.parse(t.summary)
        #expect(parsed["firstFrameMs"] == "-")
        #expect(parsed["preFirstFrameTasks"] == "0")
        #expect(parsed["work"] == "")
    }
}

@Suite("Field metrics")
struct FieldMetricsTests {
    @Test func launchHistogramBucketsAgainstTheBudget() {
        let buckets = [
            LaunchHistogram.Bucket(startMs: 0, endMs: 100, count: 0),
            LaunchHistogram.Bucket(startMs: 200, endMs: 300, count: 5),
            LaunchHistogram.Bucket(startMs: 500, endMs: 600, count: 4),
            LaunchHistogram.Bucket(startMs: 2000, endMs: 2100, count: 1),
        ]
        let s = LaunchHistogram.summarize(buckets)
        #expect(s["launch_lt400"] == "5")
        #expect(s["launch_400_800"] == "4")
        #expect(s["launch_800_1600"] == "0")
        #expect(s["launch_gte1600"] == "1")
        #expect(s["launch_count"] == "10")
        #expect(s["launch_p90_ms"] == "600")
        #expect(LaunchHistogram.summarize([]).isEmpty)
    }

    @Test func crashFreeRate() {
        let e = ExitCounts(normal: 990, crash: 4, abnormal: 3, watchdog: 2, memoryLimit: 1)
        #expect(e.total == 1000)
        #expect(abs((e.crashFreeRate ?? 0) - 0.99) < 1e-12)
        #expect(e.payload["crash_free"] == "0.9900")
        #expect(ExitCounts().crashFreeRate == nil)
    }

    @Test func diagnosticSignatureFromCallStackTree() throws {
        let json = """
        {"callStackPerThread":true,"callStacks":[
          {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"libsystem","offsetIntoBinaryTextSegment":1}]},
          {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"Aftie","offsetIntoBinaryTextSegment":4660,
            "subFrames":[{"binaryName":"SwiftUI","offsetIntoBinaryTextSegment":255,
              "subFrames":[{"binaryName":"UIKitCore","offsetIntoBinaryTextSegment":16}]}]}]}
        ]}
        """
        let sig = DiagnosticSignature.make(kind: "crash", exception: "EXC_BAD_ACCESS", callStackTreeJSON: Data(json.utf8))
        #expect(sig == "crash|EXC_BAD_ACCESS|Aftie+0x1234>SwiftUI+0xff>UIKitCore+0x10")
        #expect(DiagnosticSignature.make(kind: "hang", exception: nil, callStackTreeJSON: Data("nope".utf8)) == "hang|-|")
        let long = DiagnosticSignature.make(kind: String(repeating: "x", count: 300), exception: nil, callStackTreeJSON: nil)
        #expect(long.count == DiagnosticSignature.maxLength)
    }

    @Test func columnValuesPassTheServerChecks() {
        #expect(DeviceInfo.appVersion(short: "0.1.0", build: "1") == "0.1.0 (1)")
        #expect(DeviceInfo.appVersion(short: "1.2", build: "beta") == "1.2")
        #expect(DeviceInfo.appVersion(short: nil, build: "7") == "0 (7)")
        #expect(DeviceInfo.osVersion(from: "iPhone OS 17.5.1 (21F90)") == "17.5.1")
        #expect(DeviceInfo.osVersion(from: "unknown") == "0")
        #expect(DeviceInfo.osVersion(OperatingSystemVersion(majorVersion: 18, minorVersion: 2, patchVersion: 0)) == "18.2.0")
        #expect(DeviceInfo.deviceClass(model: "iPhone13,2") == "iphone")
        #expect(DeviceInfo.deviceClass(model: "iPad14,1") == "ipad")
        #expect(DeviceInfo.deviceClass(model: "Watch7,1") == "other")
    }
}

@Suite("Year sections")
struct YearSectionTests {
    @Test func groupsConsecutiveYearsAndKeepsGlobalIndices() {
        let days = ["2026-11-01", "2026-03-14", "2025-12-31", "2023-07-04"]
        let sections = YearSections.make(days) { String($0.prefix(4)) }
        #expect(sections.map(\.year) == ["2026", "2025", "2023"])
        #expect(sections[0].items.map { $0.index } == [0, 1])
        #expect(sections[2].items.map { $0.item } == ["2023-07-04"])
        #expect(YearSections.make([String]()) { $0 }.isEmpty)
    }
}
