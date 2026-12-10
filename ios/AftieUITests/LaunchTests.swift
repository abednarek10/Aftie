import XCTest

/// Boots the app against the in-memory FakeBackend with a seeded returning user
/// (`-uiTesting -fakeBackend -seed:returning`): no network, no Supabase, no Apple ID.
enum AftieUITest {
    static let arguments = ["-uiTesting", "-fakeBackend", "-seed:returning"]
    static let timeout: TimeInterval = 60

    static func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + extra
        app.launch()
        return app
    }

    static func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Parses the `launch.metrics` probe: "firstFrameMs=212;interactiveMs=260;preFirstFrameTasks=0;work=".
    static func parse(_ summary: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in summary.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }
}

/// M1 acceptance (ARCHITECTURE §7.2): cached shows on the first frame, nothing heavy before it,
/// and no spinners on Home or Show.
final class LaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testColdLaunchShowsCachedShowsWithNothingBeforeTheFirstFrame() throws {
        let app = AftieUITest.launch()

        XCTAssertTrue(AftieUITest.element(app, "home.masthead").waitForExistence(timeout: AftieUITest.timeout),
                      "Home should render for the seeded returning user")
        XCTAssertTrue(AftieUITest.element(app, "home.upNext").waitForExistence(timeout: 10), "Up next hero from cache")

        let probe = AftieUITest.element(app, "launch.metrics")
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        let measured = expectation(for: NSPredicate(format: "value CONTAINS 'interactiveMs=' AND NOT (value CONTAINS 'interactiveMs=-')"),
                                   evaluatedWith: probe)
        wait(for: [measured], timeout: 20)

        let summary = probe.value as? String ?? ""
        let metrics = AftieUITest.parse(summary)
        print("LaunchClock: \(summary)")
        XCTAssertEqual(metrics["preFirstFrameTasks"], "0", "work ran before the first frame: \(metrics["work"] ?? "?")")
        XCTAssertNotNil(metrics["interactiveMs"].flatMap(Int.init), summary)

        XCTAssertEqual(app.activityIndicators.count, 0, "no spinners on Home")

        // The archive is lazy: scroll down to it.
        app.swipeUp()
        XCTAssertTrue(AftieUITest.element(app, "archive.stub").waitForExistence(timeout: 10), "archive stubs from cache")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinners in the archive")
    }

    func testShowDetailOpensWithoutSpinners() throws {
        let app = AftieUITest.launch()

        let hero = AftieUITest.element(app, "home.upNext")
        XCTAssertTrue(hero.waitForExistence(timeout: AftieUITest.timeout))
        hero.tap()
        XCTAssertTrue(AftieUITest.element(app, "show.title").waitForExistence(timeout: 10))
        XCTAssertTrue(AftieUITest.element(app, "countdown.digits").waitForExistence(timeout: 10), "upcoming show counts down")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinners on an upcoming Show")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        app.swipeUp()
        let stub = AftieUITest.element(app, "archive.stub")
        XCTAssertTrue(stub.waitForExistence(timeout: 10))
        stub.tap()
        XCTAssertTrue(AftieUITest.element(app, "show.title").waitForExistence(timeout: 10))
        // The setlist comes from the fake backend; while it loads there's a skeleton, never a spinner.
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinners on an attended Show")
        XCTAssertTrue(app.staticTexts["Being in Love"].waitForExistence(timeout: 20), "setlist loaded from the fake backend")
    }

    func testLaunchPerformance() throws {
        // XCTApplicationLaunchMetric gives the regression baseline (ARCHITECTURE §7.2); no hard threshold here.
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) {
            let app = XCUIApplication()
            app.launchArguments = AftieUITest.arguments
            app.launch()
        }
    }
}
