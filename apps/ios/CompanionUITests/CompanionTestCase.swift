import XCTest

/// Drives the app against `made-up-bridge.mjs`. `TEST_RUNNER_COMPANION_CODE` holds the code to connect with.
@MainActor
class CompanionTestCase: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
        let disconnect = app.buttons["Scan a New Code"]
        if disconnect.waitForExistence(timeout: 1) { disconnect.tap() }
    }

    func code() throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment["COMPANION_CODE"])
    }

    /// What the other program beside the made-up bridge was sent. It is on the next port.
    func heardByAnotherProgram() async throws -> String {
        let (data, _) = try await URLSession.shared.data(from: anotherProgram().appending(path: "heard"))
        return String(decoding: data, as: UTF8.self)
    }

    func anotherProgram() throws -> URL {
        struct Code: Decodable { let address: URL }
        let address = try JSONDecoder().decode(Code.self, from: Data(code().utf8)).address
        var parts = try XCTUnwrap(URLComponents(url: address, resolvingAgainstBaseURL: false))
        parts.port = try XCTUnwrap(parts.port) + 1
        return try XCTUnwrap(parts.url)
    }

    func enter(_ code: String) {
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(code + "\n")
    }

    func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// The app keeps its code, so only the first test of a run is asked for it.
    func connect() throws {
        if app.secureTextFields.firstMatch.waitForExistence(timeout: 2) { enter(try code()) }
    }

    func open(_ name: String) throws {
        try connect()
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    func tapWhenReady(_ button: XCUIElement) {
        let isReady = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: button)
        wait(for: [isReady], timeout: 5)
        button.tap()
    }
}
