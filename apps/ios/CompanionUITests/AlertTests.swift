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

    func testThePhoneRegistersEachTimeTheAppComesBack() async throws {
        try allowAlerts()
        try await registers(after: 0)
        let before = try await registrations()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15))
        app.activate()
        try await registers(after: before)
    }

    private func registers(after count: Int) async throws {
        for _ in 0..<20 {
            if try await registrations() > count { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail("It did not register again")
    }

    private func registrations() async throws -> Int {
        let (data, _) = try await URLSession.shared.data(from: anotherProgram().appending(path: "registrations"))
        return try JSONDecoder().decode(Int.self, from: data)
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
