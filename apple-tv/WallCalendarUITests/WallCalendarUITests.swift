import XCTest

/// Uses the app the way a person does, with the Siri Remote, on the sample
/// calendar. The pictures it takes are attached to the test report.
final class WallCalendarUITests: XCTestCase {
    private let app = XCUIApplication()
    private let remote = XCUIRemote.shared

    override func setUp() {
        continueAfterFailure = true
    }

    private func start(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
    }

    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Presses up until the header has the focus, then along to a button.
    private func header(_ name: String) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "No button \(name)")
        for _ in 0..<12 where !headerHasFocus { remote.press(.up) }
        for _ in 0..<10 where !button.hasFocus {
            let focus = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard focus.exists else { break }
            remote.press(focus.frame.midX < button.frame.midX ? .right : .left)
        }
        XCTAssertTrue(button.hasFocus, "Couldn’t reach \(name)")
        remote.press(.select)
    }

    private var focused: XCUIElement { app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch }
    private var headerHasFocus: Bool { focused.exists && focused.frame.maxY < 150 }

    func testDashboard() {
        start("-sample")
        XCTAssertTrue(app.staticTexts["Coming up"].waitForExistence(timeout: 20))
        picture("01-dashboard")
        for _ in 0..<6 { remote.press(.down) }
        picture("02-dashboard-focus")
        remote.press(.right)
        remote.press(.select)
        picture("03-dashboard-opened")
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Coming up"].waitForExistence(timeout: 5))
    }

    func testCalendar() {
        start("-sample")
        header("Month")
        Thread.sleep(forTimeInterval: 1)
        picture("04-month")
        let before = app.staticTexts.allElementsBoundByIndex.prefix(3).map(\.label)
        remote.press(.down)
        for _ in 0..<7 { remote.press(.left) }
        picture("05-month-week-back")
        XCTAssertNotEqual(before, app.staticTexts.allElementsBoundByIndex.prefix(3).map(\.label), "Left past the edge didn’t move a week")
        remote.press(.menu)
        for _ in 0..<5 { remote.press(.down) }
        picture("06-month-later")
        remote.press(.menu)
        remote.press(.select)
        picture("07-day")
        remote.press(.menu)
        header("Week")
        picture("08-week")
        header("3 days")
        picture("09-three-days")
        remote.press(.down)
        for _ in 0..<3 { remote.press(.right) }
        picture("10-three-days-later")
    }

    func testRecipeShoppingSettings() {
        start("-sample", "-open", "recipe")
        picture("11-recipe")
        remote.press(.down); remote.press(.select)
        remote.press(.right); remote.press(.down)
        picture("12-recipe-step")
        app.terminate()
        start("-sample", "-open", "shopping")
        picture("13-shopping")
        app.terminate()
        start("-sample", "-open", "settings")
        picture("14-settings")
        app.terminate()
        start("-sample", "-open", "leftover")
        picture("15-leftover")
        app.terminate()
        start("-sample", "-open", "leaving")
        picture("16-leaving")
        remote.press(.down); remote.press(.down)
    }

    func testSlideshowWakesWithoutClicking() {
        start("-sample", "-open", "slideshow")
        let show = app.descendants(matching: .any)["slideshow"]
        XCTAssertTrue(show.waitForExistence(timeout: 20))
        picture("17-slideshow")
        remote.press(.select)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(show.exists, "The press didn’t wake the calendar")
        XCTAssertTrue(app.staticTexts["Coming up"].exists, "The press that woke it also clicked something")
        picture("18-awake")
    }

    func testSetup() {
        start("-empty")
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 20))
        picture("19-setup")
    }
}
