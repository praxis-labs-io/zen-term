import XCTest

/// iOS asks about alerts once for each install, so delete the app from the simulator before a run.
@MainActor
final class AlertTests: CompanionTestCase {
    private let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")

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
