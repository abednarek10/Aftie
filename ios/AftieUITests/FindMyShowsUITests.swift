import XCTest

/// The first 60 seconds (DESIGN §2, NORTH_STAR 100x: full history in < 60s, never a blank state), run
/// against a seeded photo library and calendar (`-scan:nights`), because CI simulators have none.
/// The fake permission answers stand in for the two system prompts.
final class FindMyShowsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(permissions: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-fakeBackend", "-seed:empty", "-scan:nights", "-permissions:\(permissions)",
                               "-slowResolve"] + extra
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { AftieUITest.element(app, id) }

    /// DESIGN §2's count: Sign in (1), Find my shows (2), Photos prompt (3), Calendar prompt (4), Keep all (5).
    /// The fake backend arrives signed in and the fixture answers the prompts, so the app-side taps are
    /// counted here and the three system taps are added.
    func testFirstRunReachesAPopulatedArchiveInFiveTapsWithNoTyping() throws {
        let started = Date()
        let app = launch(permissions: "granted")
        let counter = TapCounter()

        let primary = element(app, "findMyShows.primary")
        XCTAssertTrue(primary.waitForExistence(timeout: AftieUITest.timeout), "a brand-new archive is offered Find my shows")
        XCTAssertTrue(element(app, "findMyShows.title").exists)
        counter.tap(primary)

        let reveal = element(app, "reveal.counter")
        XCTAssertTrue(reveal.waitForExistence(timeout: 10), "the reveal opens at once")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinner while scanning")
        let keepAll = element(app, "reveal.keepAll")
        XCTAssertTrue(keepAll.waitForExistence(timeout: 60), "the scan finishes and offers Keep all")
        XCTAssertTrue(reveal.label.hasSuffix("NIGHTS OUT."), reveal.label)
        XCTAssertTrue(element(app, "reveal.card").exists, "posters are on the wall")
        XCTAssertTrue(element(app, "reveal.plus").exists, "the free scan says, once, what Aftie Plus adds")
        let revealedAfter = Date().timeIntervalSince(started)
        XCTAssertTrue(keepAll.label.hasPrefix("Keep all"), keepAll.label)
        counter.tap(keepAll)

        let count = element(app, "home.count")
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        let shows = NSPredicate(format: "label == '36 shows'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shows, object: count)], timeout: 15), .completed,
                       "the archive is full: \(count.label)")
        XCTAssertTrue(element(app, "home.upNext").waitForExistence(timeout: 10), "the calendar's next show is counting down")
        let stub = element(app, "archive.stub")
        for _ in 0..<4 where !stub.exists { app.swipeUp() }
        XCTAssertTrue(stub.waitForExistence(timeout: 10), "stubs fill the archive")
        XCTAssertEqual(app.activityIndicators.count, 0)

        let total = Date().timeIntervalSince(started)
        let withSystemTaps = counter.taps + 3
        print("TAP-BUDGET first-run: app taps=\(counter.taps), with sign-in and two system prompts=\(withSystemTaps), " +
              "characters=\(counter.characters), reveal ready after \(Int(revealedAfter))s, archive after \(Int(total))s")
        XCTAssertLessThanOrEqual(withSystemTaps, 5, "DESIGN §2: five taps")
        XCTAssertEqual(counter.characters, 0, "no typing")
        XCTAssertLessThan(total, 60, "full history in under a minute (CI simulator, 300ms per resolve batch)")
    }

    /// Everything declined: the first-night Home (DESIGN §2.2), never a blank page, and "Got more?"
    /// doesn't ask again.
    func testDeclinedPermissionsLandOnTheFirstNightHome() throws {
        let app = launch(permissions: "denied")
        let primary = element(app, "findMyShows.primary")
        XCTAssertTrue(primary.waitForExistence(timeout: AftieUITest.timeout))
        primary.tap()

        XCTAssertTrue(element(app, "home.firstNight").waitForExistence(timeout: 15), "the first-night Home, not a blank page")
        XCTAssertTrue(element(app, "home.sampleStub").exists, "Show #1 goes here.")
        XCTAssertTrue(element(app, "add.search").exists, "the search field is right there")
        XCTAssertEqual(element(app, "home.count").label, "0 shows")

        let scan = element(app, "home.gotMore.scan")
        for _ in 0..<3 where !scan.isHittable { app.swipeUp() }
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scan.tap()
        XCTAssertTrue(element(app, "home.gotMore.blocked").waitForExistence(timeout: 5), "points at Settings instead of asking again")
        XCTAssertFalse(element(app, "reveal.counter").exists, "no scan with nothing to read")
        XCTAssertEqual(app.activityIndicators.count, 0)
    }

    /// "I'll add them myself" is the same fallback, and the scan stays one tap away.
    func testIllAddThemMyselfKeepsTheScanOneTapAway() throws {
        let app = launch(permissions: "granted")
        let skip = element(app, "findMyShows.secondary")
        XCTAssertTrue(skip.waitForExistence(timeout: AftieUITest.timeout))
        skip.tap()
        XCTAssertTrue(element(app, "home.firstNight").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "home.sampleStub").exists)

        let scan = element(app, "home.gotMore.scan")
        for _ in 0..<3 where !scan.isHittable { app.swipeUp() }
        scan.tap()
        XCTAssertTrue(element(app, "reveal.keepAll").waitForExistence(timeout: 60), "Got more? runs the scan (asking for the first time)")
    }
}
