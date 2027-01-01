import XCTest

/// iOS asks about alerts once for each install, so delete the app from the simulator before a run.
@MainActor
final class AlertTests: CompanionTestCase {
    private let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Runs first, and leaves alerts on for the others.
    func testAlertsThatAreOffSaySoUntilTheyAreTurnedOnInSettings() throws {
        try connect()
        let offer = app.buttons["Allow Alerts"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10), "The app was not deleted before this run")
        offer.tap()
        let refuse = phone.alerts.buttons["Don’t Allow"]
        XCTAssertTrue(refuse.waitForExistence(timeout: 5))
        refuse.tap()
        let news = app.staticTexts["This phone's settings keep ZenTerm's alerts from showing when they come."]
        XCTAssertTrue(news.waitForExistence(timeout: 5))
        let toSettings = app.buttons["Open Settings"]
        for _ in 0..<4 where !toSettings.isHittable { app.swipeUp() }
        keep("alerts are off")
        toSettings.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let isAllowed = settings.switches["Allow Notifications"].firstMatch
        XCTAssertTrue(isAllowed.waitForExistence(timeout: 10))
        isAllowed.switches.firstMatch.tap()
        app.activate()
        XCTAssertTrue(news.waitForNonExistence(timeout: 5), "It looks again when it comes back to the screen")
    }

    func testATappedAlertOpensItsAgent() throws {
        try allowAlerts()
        XCUIDevice.shared.press(.home)
        try tapAlert()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
    }

    func testAnAlertTappedWhileTheAppIsClosedOpensItsAgent() throws {
        try allowAlerts()
        XCUIDevice.shared.press(.home)
        app.terminate()
        try tapAlert()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
    }

    func testAnAlertTappedOverAnotherAgentOpensItsOwn() throws {
        try allowAlerts()
        try open("Onboarding")
        XCTAssertTrue(app.buttons["Show the Terminal"].waitForExistence(timeout: 5))
        try tapAlert()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Onboarding"].exists)
        keep("over another agent")
    }

    private var question: XCUIElement { app.staticTexts["Which color: red or blue?"].firstMatch }

    private func allowAlerts() throws {
        try connect()
        let offer = app.buttons["Allow Alerts"]
        guard offer.waitForExistence(timeout: 3) else { return }
        keep("offer")
        offer.tap()
        let allow = phone.alerts.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        allow.tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
    }

    private func tapAlert() throws {
        let alert = phone.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Needs You'"))
            .firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        let picture = XCTAttachment(screenshot: phone.screenshot())
        picture.name = "alert"
        picture.lifetime = .keepAlways
        add(picture)
        alert.tap()
    }
}
