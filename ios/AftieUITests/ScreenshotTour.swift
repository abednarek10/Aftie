import XCTest

/// The design tour for the founder: full-screen PNGs of every key screen, at the simulator's native
/// scale, with realistic seeded data (`-seed:tour`, the seeded scan). Runs only when
/// `TEST_RUNNER_SCREENSHOT_DIR` is set (the CI `screenshots` job); the PNGs are named in tour order.
final class ScreenshotTour: XCTestCase {
    private var dir: URL?

    override func setUpWithError() throws {
        continueAfterFailure = true
        let path = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"]
        try XCTSkipIf(path == nil || path?.isEmpty == true, "set TEST_RUNNER_SCREENSHOT_DIR to run the screenshot tour")
        dir = URL(fileURLWithPath: path!)
        try FileManager.default.createDirectory(at: dir!, withIntermediateDirectories: true)
    }

    private func launch(_ seed: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-fakeBackend", "-seed:\(seed)"] + extra
        app.launch()
        return app
    }

    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement { AftieUITest.element(app, id) }

    /// Lets motion settle, then writes the screen as `<name>.png`.
    private func shot(_ name: String, settle: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: settle)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir else { return }
        do {
            try screenshot.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
            print("SCREENSHOT \(name).png")
        } catch {
            XCTFail("couldn't write \(name).png: \(error)")
        }
    }

    /// The tour seed's show `n` (PreviewSeed.id(0xC, n)), opened on launch.
    private func launchShow(_ n: Int) -> XCUIApplication {
        let url = String(format: "aftie://show/00000000-0000-4000-8000-%04X%08X", 0xC, n)
        let app = launch("tour", ["-openURL:\(url)"])
        XCTAssertTrue(el(app, "show.title").waitForExistence(timeout: AftieUITest.timeout), "show \(n) opened")
        return app
    }

    func testTour() throws {
        // 01 Sign in.
        var app = launch("signedOut")
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: AftieUITest.timeout))
        shot("01-sign-in", settle: 2.5)

        // 03 Find my shows primer, then 02 the brand-new Home behind "I'll add them myself".
        app = launch("empty", ["-scan:nights", "-permissions:granted"])
        XCTAssertTrue(el(app, "findMyShows.primary").waitForExistence(timeout: AftieUITest.timeout))
        shot("03-find-my-shows-primer")
        el(app, "findMyShows.secondary").tap()
        XCTAssertTrue(el(app, "home.firstNight").waitForExistence(timeout: 15))
        shot("02-home-brand-new")

        // 04 The reveal mid-stream, 05 Keep all.
        app = launch("empty", ["-scan:nights", "-permissions:granted", "-staggerResolve"])
        XCTAssertTrue(el(app, "findMyShows.primary").waitForExistence(timeout: AftieUITest.timeout))
        el(app, "findMyShows.primary").tap()
        XCTAssertTrue(el(app, "reveal.card").waitForExistence(timeout: 20))
        shot("04-reveal-streaming", settle: 0.8)
        XCTAssertTrue(el(app, "reveal.keepAll").waitForExistence(timeout: 30))
        shot("05-reveal-keep-all")

        // 06–08 Home for a returning user; 09–10 Add; 11–15 the Show and its recap; 16 Settings.
        app = launch("tour", ["-slowSearch"])
        XCTAssertTrue(el(app, "home.upNext").waitForExistence(timeout: AftieUITest.timeout))
        shot("06-home-up-next")
        app.swipeUp()
        shot("07-home-upcoming-still-ringing")
        app.swipeUp()
        app.swipeUp()
        shot("08-home-archive")
        app.swipeDown()
        app.swipeDown()
        app.swipeDown()

        let add = el(app, "home.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        shot("09-add-empty")
        app.typeText("wet")
        _ = el(app, "add.skeleton").waitForExistence(timeout: 5)
        shot("10-add-results-streaming", settle: 0.3)
        el(app, "add.close").tap()
        XCTAssertTrue(el(app, "add.search").waitToDisappear(timeout: 10))

        app = launchShow(2) // Fontaines D.C., 12 days out
        shot("11-show-countdown")
        app = launchShow(1) // Big Thief, tonight
        shot("12-show-day-of")
        app = launchShow(5) // Wednesday, two nights ago: still ringing
        _ = app.staticTexts["Bull Believer"].waitForExistence(timeout: 15)
        shot("13-show-recap-with-setlist")
        let line = el(app, "show.addLine")
        for _ in 0..<3 where !line.isHittable { app.swipeUp() }
        line.tap()
        XCTAssertTrue(el(app, "recap.keep").waitForExistence(timeout: 10))
        shot("15-recap-sheet")
        app = launchShow(7) // Wet Leg, rated and kept
        _ = app.staticTexts["Being in Love"].waitForExistence(timeout: 15)
        shot("14-show-archive-with-setlist")

        app = launch("tour")
        XCTAssertTrue(el(app, "home.upNext").waitForExistence(timeout: AftieUITest.timeout))
        let settings = el(app, "home.settings")
        for _ in 0..<8 where !settings.isHittable { app.swipeUp() }
        settings.tap()
        XCTAssertTrue(el(app, "settings").waitForExistence(timeout: 10))
        shot("16-settings-privacy")

        // 17 Everything declined: the first-night Home, and Got more? points at Settings.
        app = launch("empty", ["-scan:nights", "-permissions:denied"])
        XCTAssertTrue(el(app, "findMyShows.primary").waitForExistence(timeout: AftieUITest.timeout))
        el(app, "findMyShows.primary").tap()
        XCTAssertTrue(el(app, "home.firstNight").waitForExistence(timeout: 15))
        let scan = el(app, "home.gotMore.scan")
        for _ in 0..<3 where !scan.isHittable { app.swipeUp() }
        scan.tap()
        _ = el(app, "home.gotMore.blocked").waitForExistence(timeout: 5)
        shot("17-declined-fallback")
    }
}
