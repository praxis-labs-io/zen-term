import XCTest

/// iOS asks about alerts once for each install, so delete the app from the simulator before a run.
@MainActor
final class HiddenAlertTests: CompanionTestCase {
    func testAPhoneThatDoesNotAllowAlertsSaysSo() throws {
        try connect()
        let offer = app.buttons["Allow Alerts"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10))
        offer.tap()
        let refuse = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Don’t Allow"]
        XCTAssertTrue(refuse.waitForExistence(timeout: 5))
        refuse.tap()
        let news = app.staticTexts["This phone's settings keep ZenTerm's alerts from showing when they come."]
        XCTAssertTrue(news.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(news.waitForExistence(timeout: 10), "It says so at each launch")
        let toSettings = app.buttons["Open Settings"]
        for _ in 0..<4 where !toSettings.isHittable { app.swipeUp() }
        keep("alerts are off")
        toSettings.tap()
        XCTAssertTrue(
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 10))
    }
}
