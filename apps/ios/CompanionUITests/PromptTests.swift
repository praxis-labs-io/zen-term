import XCTest

/// Each test uses an agent of its own, since an answer changes it for as long as the bridge runs.
@MainActor
final class PromptTests: CompanionTestCase {
    func testAChoiceAnswersThePrompt() throws {
        try open("Settings redesign with a name long enough to wrap")
        XCTAssertTrue(app.staticTexts["Run this command?"].waitForExistence(timeout: 5))
        keep("command")
        tapWhenReady(app.buttons["Yes"])
        XCTAssertTrue(app.staticTexts["You picked 1."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Run this command?"].exists)
        keep("working")
    }

    func testAReplyTurnsTheQuestionDown() throws {
        try open("Pick a color")
        XCTAssertTrue(app.staticTexts["Which color: red or blue?"].firstMatch.waitForExistence(timeout: 5))
        keep("question")
        let field = app.textFields["Answer in your own words"].firstMatch
        field.tap()
        field.typeText("Green")
        keep("typing")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["The prompt was turned down. Sent."].waitForExistence(timeout: 8))
    }

    func testQuestionsAreAnsweredInTurnAndReadBackBeforeTheyAreSent() throws {
        try open("Onboarding")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Ask me about the guide")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["3 questions"].waitForExistence(timeout: 20))
        keep("first question")
        tapWhenReady(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Drop the shortcuts'")).firstMatch)
        XCTAssertTrue(app.staticTexts["1 of 3 answered"].waitForExistence(timeout: 5))
        keep("takes several")
        let pages = ["Home", "Agents"].map { name in
            app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        for page in pages {
            XCTAssertFalse(page.isSelected)
            tapWhenReady(page)
            expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: page)
            waitForExpectations(timeout: 5)
        }
        keep("two are on")
        tapWhenReady(app.buttons["Next"])
        XCTAssertTrue(app.staticTexts["Who merges it?"].waitForExistence(timeout: 5))
        keep("last question")
        tapWhenReady(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Ask me first'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Your Answers"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Links, Home, Agents"].exists)
        keep("answers")
        tapWhenReady(app.buttons["Submit Answers"])
        XCTAssertTrue(app.staticTexts["I have what I need."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Length, Drop the shortcuts"].exists)
        keep("answered")
    }

    func testAPromptItCannotReadGivesKeys() throws {
        try open("Trust a folder")
        XCTAssertTrue(app.buttons["Escape"].waitForExistence(timeout: 5))
        keep("keys")
        tapWhenReady(app.buttons["Return"])
        XCTAssertTrue(app.staticTexts["⏺\u{FE0E} You picked enter."].waitForExistence(timeout: 5))
    }

    func testStopThenEndSaysWhatEnds() throws {
        try open("Onboarding")
        tapWhenReady(app.buttons["Stop"])
        XCTAssertTrue(app.staticTexts["Interrupted"].waitForExistence(timeout: 5))
        app.buttons["ZenTerm"].tap()
        let agent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Onboarding'")).firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        agent.press(forDuration: 1)
        XCTAssertTrue(app.buttons["End…"].waitForExistence(timeout: 3))
        keep("touch and hold")
        app.buttons["End…"].tap()
        let warning = "This stops Onboarding on air. It also stops what it started: dev server."
        XCTAssertTrue(app.staticTexts[warning].waitForExistence(timeout: 5))
        keep("end")
        app.buttons["End"].tap()
        XCTAssertTrue(agent.waitForNonExistence(timeout: 5))
    }
}
