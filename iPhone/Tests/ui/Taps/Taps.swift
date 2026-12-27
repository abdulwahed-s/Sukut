import XCTest

/// Drives the installed app with real taps and swipes. Texts come from the language under test, so both languages run the same steps.
class Taps: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "io.github.altarafiya.Sukut.browser")
    var arabic: Bool { ProcessInfo.processInfo.environment["SUKUT_LANGUAGE"] == "ar" }
    func T(_ english: String, _ arabicText: String) -> String { arabic ? arabicText : english }
    let page = "http://127.0.0.1:8765/index.html?kind=webm"

    override func setUp() { continueAfterFailure = false }

    func start(_ more: [String] = []) {
        app.launchArguments = ["-AppleLanguages", arabic ? "(ar)" : "(en)", "-AppleLocale", arabic ? "ar_SA" : "en_US", "-introSeen", "YES"] + more
        app.launch()
    }
    func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name + (arabic ? "-ar" : "-en")
        shot.lifetime = .keepAlways
        add(shot)
    }
    func wait(_ element: XCUIElement, _ seconds: Double = 8, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "missing: \(element)", file: file, line: line)
    }
    /// Home scrolls below the bar at the bottom, where a tap would reach the bar.
    func showOnHome(_ tile: XCUIElement, line: UInt = #line) {
        wait(tile, line: line)
        for _ in 0..<4 where tile.frame.maxY > app.frame.height - 100 { app.swipeUp(velocity: .slow); usleep(600_000) }
        XCTAssertLessThan(tile.frame.maxY, app.frame.height - 100, "stays below the bar", line: line)
    }
    /// Waits until something becomes true, because sound states change by themselves.
    func until(_ what: String, _ seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line, _ test: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return }; usleep(200_000) }
        XCTFail("never happened: \(what)", file: file, line: line)
    }
    var sukut: XCUIElement { app.buttons["sukut-button"] }
    func type(_ address: String) {
        let field = app.textFields["address-field"].exists ? app.textFields["address-field"] : app.descendants(matching: .any)["address-field"]
        wait(field)
        field.typeText(address + "\n")
    }
}
