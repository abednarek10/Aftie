import XCTest

/// Counts every touch that changes state (DESIGN §3 counting rule) and the characters typed.
final class TapCounter {
    private(set) var taps = 0
    private(set) var characters = 0

    func tap(_ element: XCUIElement) {
        taps += 1
        element.tap()
    }

    func type(_ text: String, in app: XCUIApplication) {
        characters += text.count
        app.typeText(text)
    }
}

extension XCUIElement {
    /// Waits until the element is gone.
    func waitToDisappear(timeout: TimeInterval) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: self)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }
}

enum Seed {
    /// `PreviewSeed.seedCatalog()`: Wet Leg at Alexandra Palace in 40 days, and Radiohead at Heaton Park in 2017.
    static let upcomingWetLeg = "add.result.00000000-0000-4000-8000-000F00000001"
    static let radiohead2017 = "add.result.00000000-0000-4000-8000-000F00000002"
}

/// NORTH_STAR 100x bar: add an upcoming show in ≤ 2 taps plus typing (DESIGN §3.0: "open Add, tap
/// result"); log a past show in ≤ 3 taps and ≤ 6 characters. Counted, not estimated.
final class AddShowTapBudgetTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openAdd(_ app: XCUIApplication, _ counter: TapCounter) {
        let add = AftieUITest.element(app, "home.add")
        XCTAssertTrue(add.waitForExistence(timeout: AftieUITest.timeout))
        counter.tap(add)
        XCTAssertTrue(AftieUITest.element(app, "add.search").waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10),
                      "the field is focused when Add opens: typing needs no extra tap")
    }

    func testAnUpcomingShowTakesTwoTapsAndAFewLetters() throws {
        let app = AftieUITest.launch()
        let counter = TapCounter()
        openAdd(app, counter)
        XCTAssertFalse(app.buttons["Already went"].exists, "no Going / Already went toggle: the date decides")

        counter.type("wet l", in: app)
        let row = AftieUITest.element(app, Seed.upcomingWetLeg)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the upcoming show is found")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinner while searching")
        counter.tap(row)

        // The Stamp lasts 0.85s, often less than XCUITest's idle wait after a tap, so check the
        // outcome instead: the layer goes away by itself and the show is on Home.
        XCTAssertTrue(AftieUITest.element(app, "add.search").waitToDisappear(timeout: 10), "the layer goes away by itself")
        let onHome = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Alexandra Palace'")).firstMatch
        if !onHome.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(onHome.waitForExistence(timeout: 10), "the new show is in Up next on Home")

        print("TAP-BUDGET upcoming: taps=\(counter.taps) characters=\(counter.characters)")
        XCTAssertLessThanOrEqual(counter.taps, 2, "NORTH_STAR: add an upcoming show in two taps")
    }

    func testAPastShowTakesAtMostThreeTapsAndSixCharacters() throws {
        let app = AftieUITest.launch()
        let counter = TapCounter()
        openAdd(app, counter)

        counter.type("rad 17", in: app)
        let row = AftieUITest.element(app, Seed.radiohead2017)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the year narrows the search: 2017")
        counter.tap(row)
        XCTAssertTrue(AftieUITest.element(app, "add.search").waitToDisappear(timeout: 10), "the layer goes away by itself")
        // 2017 is the oldest show in the seeded archive, so it files in as Show 1.
        let stub = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Show 1. Radiohead'")).firstMatch
        for _ in 0..<6 where !stub.exists { app.swipeUp() }
        XCTAssertTrue(stub.waitForExistence(timeout: 10), "the past show is in the archive as a numbered stub")

        print("TAP-BUDGET past: taps=\(counter.taps) characters=\(counter.characters)")
        XCTAssertLessThanOrEqual(counter.taps, 3, "NORTH_STAR: log a past show in ≤ 3 taps")
        XCTAssertLessThanOrEqual(counter.characters, 6, "NORTH_STAR: ≤ 6 characters")
    }
}

/// NORTH_STAR P7: no spinners on primary paths. Search is slowed down on purpose (`-slowSearch`):
/// the wait shows skeleton rows and a fader line, never an activity indicator.
final class NoSpinnerWaveBTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testASlowSearchShowsSkeletonsNotASpinner() throws {
        let app = AftieUITest.launch(["-slowSearch"])
        let add = AftieUITest.element(app, "home.add")
        XCTAssertTrue(add.waitForExistence(timeout: AftieUITest.timeout))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("wet")
        XCTAssertTrue(AftieUITest.element(app, "add.skeleton").waitForExistence(timeout: 5), "skeleton rows while remote is slow")
        XCTAssertEqual(app.activityIndicators.count, 0, "no spinner while waiting")
        XCTAssertTrue(AftieUITest.element(app, Seed.upcomingWetLeg).waitForExistence(timeout: 15))
        XCTAssertEqual(app.activityIndicators.count, 0)
    }

    func testRemovingAShowOffersUndoInsteadOfAConfirmation() throws {
        let app = AftieUITest.launch()
        let hero = AftieUITest.element(app, "home.upNext")
        XCTAssertTrue(hero.waitForExistence(timeout: AftieUITest.timeout))
        hero.tap()
        let menu = AftieUITest.element(app, "show.menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let remove = app.buttons["Remove show"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()

        XCTAssertEqual(app.alerts.count, 0, "no confirmation dialog")
        XCTAssertFalse(app.sheets.firstMatch.exists, "no confirmation sheet")
        let undo = AftieUITest.element(app, "undo.button")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Removed. Undo")
        let fontaines = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Fontaines'")).firstMatch
        XCTAssertTrue(fontaines.waitToDisappear(timeout: 5), "removed at once")
        undo.tap()
        XCTAssertTrue(fontaines.waitForExistence(timeout: 5), "undo brings the show back")
        XCTAssertEqual(app.activityIndicators.count, 0)
    }
}

/// DESIGN §5.4: the archive is a wall of ticket stubs, numbered, under year headers.
final class ArchiveStubTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testTheArchiveRendersAsNumberedStubsByYear() throws {
        let app = AftieUITest.launch()
        XCTAssertTrue(AftieUITest.element(app, "home.masthead").waitForExistence(timeout: AftieUITest.timeout))
        let count = AftieUITest.element(app, "home.count")
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertEqual(count.label, "3 shows", "the masthead counts attended shows")

        let stub = AftieUITest.element(app, "archive.stub")
        for _ in 0..<4 where !stub.exists { app.swipeUp() }
        XCTAssertTrue(stub.waitForExistence(timeout: 10), "archive rows are stubs")

        // Newest first; the newest of three attended shows is No. 3, rated 9 (4.5 bars).
        let numbered = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Show 3. Wet Leg'")).firstMatch
        XCTAssertTrue(numbered.waitForExistence(timeout: 5), "each stub carries its Show number")
        XCTAssertTrue(numbered.label.contains("Rated 4 and a half out of 5"), "rating as a five-bar meter: \(numbered.label)")

        let year = Calendar.current.component(.year, from: Date().addingTimeInterval(-30 * 86_400))
        XCTAssertTrue(AftieUITest.element(app, "archive.year.\(year)").waitForExistence(timeout: 5), "stubs sit under year headers")
        XCTAssertEqual(app.activityIndicators.count, 0)
    }
}
