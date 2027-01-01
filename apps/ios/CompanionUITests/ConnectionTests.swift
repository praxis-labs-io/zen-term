import XCTest

/// Starts without a code, so a test that only needs the list belongs to another class.
@MainActor
final class ConnectionTests: CompanionTestCase {
    func testACodeWithAnotherTokenSaysSoAndLetsGo() throws {
        enter(try code().replacingOccurrences(of: #""token":""#, with: #""token":"wrong"#))
        XCTAssertTrue(
            app.staticTexts[
                "What answers at your Mac is not the bridge this phone connected to. If its token was replaced, scan a new code."
            ].waitForExistence(timeout: 10))
        keep("another token")
        app.buttons["Scan a New Code"].tap()
        enter("not a code")
        XCTAssertTrue(app.staticTexts["That is not a ZenTerm code."].waitForExistence(timeout: 5))
        keep("refused")
    }

    func testAnotherProgramGetsNoTokenAndThePhoneSaysWhatToDo() async throws {
        enter(#"{"address":"\#(try anotherProgram())","token":"only-for-the-bridge"}"#)
        XCTAssertTrue(
            app.staticTexts[
                "What answers at your Mac does not show that it is ZenTerm's bridge. If the bridge is running there, it needs an update."
            ].waitForExistence(timeout: 10))
        keep("another program")
        try await Task.sleep(for: .seconds(7))
        let heard = try await heardByAnotherProgram()
        XCTAssertTrue(heard.contains("/api/home"))
        XCTAssertFalse(heard.contains("only-for-the-bridge"))
        XCTAssertFalse(heard.contains("Bearer"))
    }

    func testAMacThatIsAwaySaysSoAndLetsGo() {
        enter(#"{"address":"http://localhost:1","token":"x"}"#)
        XCTAssertTrue(
            app.staticTexts["Your Mac is not answering. Check that it is awake and Tailscale is on."].waitForExistence(
                timeout: 10))
        keep("away")
        app.buttons["Scan a New Code"].tap()
        XCTAssertTrue(app.staticTexts["Connect to Your Mac"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Connect to Your Mac"].waitForExistence(timeout: 5))
    }

    func testTheListOpensAnAgentAndIsKeptForTheNextLaunch() throws {
        enter(try code())
        XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 10))
        keep("list")
        app.staticTexts["Onboarding"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ZenTerm"].waitForExistence(timeout: 5))
        keep("agent")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 10))
    }

    func testTheListShowsPrioritiesWorkspacesAndOneMachine() throws {
        try connect()
        XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 10))
        app.buttons["Show by Workspace"].tap()
        XCTAssertTrue(app.staticTexts["Website, desk"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Needs You"].exists)
        XCTAssertTrue(app.staticTexts["Welcome tests"].exists)
        XCTAssertFalse(app.staticTexts["simulator"].exists)
        let gaps = [
            ("Zen Term, air", "Settings redesign with a name long enough to wrap"),
            ("Zen Term: fix/login, air", "Fix login"),
        ]
        .map { app.staticTexts[$1].frame.minY - app.staticTexts[$0].frame.maxY }
        XCTAssertEqual(gaps[0], gaps[1], accuracy: 1, "A row without a second line sits as close to its workspace")
        keep("workspaces")
        XCTAssertFalse(app.staticTexts["cargo"].exists)
        app.buttons["3 running"].tap()
        XCTAssertTrue(app.staticTexts["simulator"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["cargo"].exists, "A helper on another machine brings its programs")
        XCTAssertEqual(app.staticTexts["Linux build"].frame.minX, app.staticTexts["Welcome tests"].frame.minX)
        let starts = ["Onboarding", "Welcome tests", "simulator"].map { app.staticTexts[$0].frame.minX }
        XCTAssertEqual(starts, starts.sorted())
        XCTAssertEqual(Set(starts).count, 3)
        XCTAssertEqual(app.staticTexts["Welcome tests"].frame.minX, app.staticTexts["dev server"].frame.minX)
        keep("workspace open")
        app.buttons["3 running"].tap()
        XCTAssertTrue(app.staticTexts["simulator"].waitForNonExistence(timeout: 5))
        app.buttons["desk"].tap()
        XCTAssertTrue(app.staticTexts["Website"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Onboarding"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["tests"].exists)
        XCTAssertTrue(app.staticTexts["Linux build"].exists)
        app.buttons["2 running"].tap()
        XCTAssertTrue(app.staticTexts["tests"].waitForExistence(timeout: 5))
        keep("desk")
        app.buttons["laptop"].tap()
        XCTAssertTrue(
            app.staticTexts["Not Connected, It may be asleep. ZenTerm keeps trying to reach it."].waitForExistence(
                timeout: 5))
        keep("laptop")
        app.buttons["Show by Priority"].tap()
        app.buttons["All"].tap()
        XCTAssertTrue(app.staticTexts["Needs You"].waitForExistence(timeout: 5))
    }
}
