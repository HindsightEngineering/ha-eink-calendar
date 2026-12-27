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
    /// What has the highlight. The system reports it a little late after a page turns.
    private var label: String { focused.waitForExistence(timeout: 5) ? focused.label : "nothing" }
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

    private func press(_ button: XCUIRemote.Button, until found: @autoclosure () -> Bool, most: Int = 10) {
        for _ in 0..<most where !found() { remote.press(button); Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertTrue(found())
    }

    private func pressOnce(_ button: XCUIRemote.Button) -> String {
        remote.press(button)
        Thread.sleep(forTimeInterval: 0.6)
        let label = label
        // Sometimes the system names no highlighted element although the
        // recording shows one. Then a step to the next day and back tells.
        guard label == "nothing", button != .right else { return label }
        remote.press(.right)
        Thread.sleep(forTimeInterval: 0.6)
        guard let next = date(self.label) else { return label }
        remote.press(.left)
        Thread.sleep(forTimeInterval: 0.6)
        return next.addingTimeInterval(-86_400 + 3_600).formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Locale(identifier: "en_US")))
    }

    /// The day a cell stands for, from "Sunday, December 27, Farmers market…".
    private func date(_ label: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US")
        format.dateFormat = "EEEE, MMMM d yyyy"
        let day = label.components(separatedBy: ", ").prefix(2).joined(separator: ", ")
        let year = Calendar.current.component(.year, from: Date())
        return [year, year + 1].lazy.compactMap { y -> Date? in
            guard let date = format.date(from: "\(day) \(y)"), format.string(from: date) == "\(day) \(y)" else { return nil }
            return date
        }.first
    }

    private func days(_ a: String, _ b: String) -> Int? {
        guard let a = date(a), let b = date(b) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    func testCalendar() {
        start("-sample")
        header("Month")
        Thread.sleep(forTimeInterval: 1)
        picture("04-month")
        press(.down, until: date(label) != nil)
        // To the left edge, one day per press and no more.
        var here = label
        for _ in 0..<6 where !here.hasPrefix("Sunday") {
            let next = pressOnce(.left)
            XCTAssertEqual(days(here, next), -1, "\(here) to \(next)")
            here = next
        }
        // One more goes back a week, and the highlight stays in its place.
        var next = pressOnce(.left)
        XCTAssertEqual(days(here, next), -7, "\(here) to \(next)")
        picture("05-month-week-back")
        remote.press(.menu)                 // back to this week, not out of the app
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", here)).firstMatch.exists, "Back didn’t return to this week")
        XCTAssertEqual(app.state, .runningForeground)
        for _ in 0..<4 {
            next = pressOnce(.down)
            XCTAssertEqual(days(here, next), 7, "\(here) to \(next)")
            here = next
        }
        next = pressOnce(.down)
        XCTAssertEqual(days(here, next), 28, "\(here) to \(next)")
        picture("06-month-later")
        remote.press(.menu)
        header("Week")
        picture("08-week")
        header("3 days")
        picture("09-three-days")
        press(.down, until: date(label) != nil)
        press(.left, until: date(label).map(Calendar.current.isDateInToday) == true)
        here = label
        for step in [1, 1, 3] {
            next = pressOnce(.right)
            XCTAssertEqual(days(here, next), step, "\(here) to \(next)")
            here = next
        }
        picture("10-three-days-later")
        remote.press(.menu)
        Thread.sleep(forTimeInterval: 0.6)
        press(.left, until: date(label).map(Calendar.current.isDateInToday) == true)
        remote.press(.select)
        picture("07-day")
    }

    /// Setting it up the way a person does, against TestServer/server.py.
    func testConnect() throws {
        let links = ProcessInfo.processInfo.environment["CALENDAR_LINKS"] ?? ""
        guard let link = links.split(separator: ",").last.map(String.init) else { throw XCTSkip("No test server") }
        start("-empty")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        for _ in 0..<4 where !field.hasFocus { remote.press(.up) }
        remote.press(.select)
        Thread.sleep(forTimeInterval: 2)
        app.typeText(link)
        picture("20-typing")
        app.typeText("\n")
        Thread.sleep(forTimeInterval: 2)
        if app.buttons["Connect"].exists {
            for _ in 0..<3 where !app.buttons["Connect"].hasFocus { remote.press(.down) }
            remote.press(.select)
        }
        XCTAssertTrue(app.buttons["Dashboard"].waitForExistence(timeout: 20), "Didn’t connect")
        Thread.sleep(forTimeInterval: 3)
        picture("21-connected")
        app.terminate()
        start()     // the link is remembered
        XCTAssertTrue(app.buttons["Dashboard"].waitForExistence(timeout: 20), "Forgot the link")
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
        let ok = app.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 10))
        picture("16-leaving")
        XCTAssertTrue(ok.hasFocus, "The reminder can’t be put away with one click")
        remote.press(.select)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(ok.exists)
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
        remote.press(.home)
        Thread.sleep(forTimeInterval: 2)
        picture("22-home-screen")
    }
}
