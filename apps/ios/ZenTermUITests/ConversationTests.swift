import XCTest

@MainActor
final class ConversationTests: CompanionTestCase {
    func testAnAgentOpensOnItsMessagesWithItsTerminalOneTapAway() throws {
        try open("Onboarding")
        XCTAssertTrue(app.staticTexts["Go ahead"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Edited Welcome.swift +42, ran a command"].exists)
        keep("messages")
        app.swipeDown()
        keep("messages above")
        app.buttons["Show the Terminal"].tap()
        XCTAssertTrue(
            app.staticTexts["⏺\u{FE0E} I moved the welcome screen into its own file."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Go ahead"].exists)
        app.buttons["Show the Messages"].tap()
        XCTAssertTrue(app.staticTexts["Go ahead"].waitForExistence(timeout: 5))
        let field = app.textFields.firstMatch
        field.tap()
        keep("typing")
        for letter in "And teh" { app.keyboards.keys[letter == " " ? "space" : String(letter)].firstMatch.tap() }
        keep("before sending")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(["", field.placeholderValue].contains(field.value as? String))
        XCTAssertTrue(app.staticTexts["Sending…"].exists)
        let mine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'And t'"))
        XCTAssertEqual(mine.count, 1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 2), "sending hides the keyboard")
        keep("sending")
        field.tap()
        field.typeText("Next")
        XCTAssertTrue(app.staticTexts["Queued"].waitForExistence(timeout: 5))
        XCTAssertEqual(mine.count, 1)
        keep("queued")
        XCTAssertTrue(app.staticTexts["Queued"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(mine.count, 1)
        XCTAssertEqual(field.value as? String, "Next")
    }

    func testATapOrAScrollInTheMessagesHidesTheKeyboard() throws {
        try open("Onboarding")
        let keyboard = app.keyboards.firstMatch
        let field = app.textFields.firstMatch
        let text = app.staticTexts["The old file stays until the tests pass."].firstMatch
        let blank = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4))
        for (place, tap) in [("text", { text.tap() }), ("blank space", { blank.tap() })] {
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 3))
            waitUntilStill(field)
            keep("before a tap on \(place)")
            tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 2), "a tap on \(place) hides it")
        }
        field.tap()
        field.typeText("Next")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 2), "a scroll hides it")
        XCTAssertEqual(field.value as? String, "Next")
        keep("keyboard hidden")
    }

    func testAnArrowLeadsBackToTheEnd() throws {
        try open("Settings redesign with a name long enough to wrap")
        XCTAssertTrue(app.buttons["Picture"].waitForExistence(timeout: 8))
        let arrow = app.buttons["Scroll to the End"]
        let thread = app.scrollViews.firstMatch
        XCTAssertTrue(arrow.waitForNonExistence(timeout: 3))
        thread.swipeDown()
        XCTAssertTrue(arrow.waitForExistence(timeout: 3))
        keep("above the end")
        arrow.tap()
        XCTAssertTrue(arrow.waitForNonExistence(timeout: 3))
        keep("at the end")
    }

    func testAQueuedMessageIsTakenBackEditedAndSentAgain() throws {
        try open("Onboarding")
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("Use blue")
        tapWhenReady(app.buttons["Send"])
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        keep("can be edited")
        tapWhenReady(edit)
        let isBack = expectation(
            for: NSPredicate(format: "value == 'Use blue'"), evaluatedWith: app.textFields.firstMatch)
        wait(for: [isBack], timeout: 5)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(edit.exists)
        XCTAssertFalse(app.staticTexts["Use blue"].exists)
        keep("taken back")
        app.textFields.firstMatch.typeText(" please")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["Queued"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Use blue please"].exists)
        XCTAssertTrue(app.staticTexts["Queued"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Use blue'")).count, 1)
        keep("taken by the agent")
    }

    func testADraftLeftAtTheMacIsShownAndSent() throws {
        try open("Welcome tests")
        let draft = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Also run them'"))
        let send = app.buttons["Send Draft"]
        XCTAssertTrue(send.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Clear Draft"].exists)
        XCTAssertEqual(draft.count, 1)
        keep("draft at the Mac")
        tapWhenReady(app.buttons["Show the Terminal"])
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("Go on")
        tapWhenReady(app.buttons["Send"])
        let news = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Queued. It goes in once'"))
        XCTAssertTrue(news.firstMatch.waitForExistence(timeout: 6))
        keep("queued behind it")
        XCTAssertTrue(news.firstMatch.waitForNonExistence(timeout: 10), "the news is over once the message is in")
        tapWhenReady(send)
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        app.buttons["Show the Messages"].tap()
        XCTAssertTrue(draft.firstMatch.waitForExistence(timeout: 5))
        keep("draft sent")
    }

    func testAnAgentThatIsDoneIsIdleOnceItIsOpened() throws {
        try connect()
        XCTAssertTrue(app.staticTexts["Done"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Idle"].exists)
        try open("Fix login")
        XCTAssertTrue(app.navigationBars.staticTexts["Fix login"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Idle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Done"].exists)
    }

    func testWhatIsWrittenStaysWhileAnotherProgramHasTheBridgesPort() async throws {
        try open("Onboarding")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Lose the Mac")
        tapWhenReady(app.buttons["Send"])
        field.tap()
        field.typeText("Half a thought")
        let away = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'What answers at your Mac'"))
            .firstMatch
        XCTAssertTrue(away.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Half a thought")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        keep("writing while the Mac is away")
        XCTAssertTrue(away.waitForNonExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, "Half a thought")
        let heard = try await heardByAnotherProgram()
        XCTAssertTrue(heard.contains("/api/home"))
        XCTAssertFalse(heard.contains("Bearer x"), "It gets the pass of the run that ended, and never the token")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["Sending…"].waitForExistence(timeout: 2))
    }

    func testAMessageThatComesBackAfterItsScreenWasLeftSaysSo() throws {
        try open("Onboarding")
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("Refuse this late")
        tapWhenReady(app.buttons["Send"])
        app.navigationBars.buttons.firstMatch.tap()
        let news = app.alerts["Your Message Came Back"]
        XCTAssertTrue(news.waitForExistence(timeout: 8))
        XCTAssertTrue(news.staticTexts["Onboarding: This agent has ended."].exists)
        keep("came back")
        news.buttons["Open"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Refuse this late")
        XCTAssertTrue(app.staticTexts["This agent has ended."].exists)
    }

    func testEachOfTwoMessagesThatComeBackTogetherSaysSo() throws {
        let texts = ["Onboarding": "Refuse this with the next", "Linux build": "Refuse this late"]
        try connect()
        let field = app.textFields.firstMatch
        for name in ["Onboarding", "Linux build"] {
            let row = app.staticTexts[name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(try XCTUnwrap(texts[name]))
            tapWhenReady(app.buttons["Send"])
            app.navigationBars.buttons.firstMatch.tap()
        }
        let news = app.alerts["Your Message Came Back"]
        XCTAssertTrue(news.waitForExistence(timeout: 8))
        let isOnboarding = news.staticTexts["Onboarding: This agent has ended."].exists
        news.buttons["Dismiss"].tap()
        let second = isOnboarding ? "Linux build" : "Onboarding"
        XCTAssertTrue(news.staticTexts["\(second): This agent has ended."].waitForExistence(timeout: 5))
        keep("the second of two")
        news.buttons["Open"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, texts[second])
    }

    func testAPictureGoesWithAMessage() throws {
        try open("Onboarding")
        app.buttons["Add Pictures"].tap()
        let photos = app.scrollViews.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        keep("picker")
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        app.buttons["Add"].firstMatch.tap()
        let removals = app.buttons.matching(identifier: "Remove Picture")
        XCTAssertTrue(removals.element(boundBy: 1).waitForExistence(timeout: 10))
        keep("two pictures")
        try openAndClose(app.buttons["Picture"].firstMatch, as: "opened before it is sent")
        removals.firstMatch.tap()
        XCTAssertTrue(removals.element(boundBy: 1).waitForNonExistence(timeout: 2))
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("Look at this\n\nIt has two lines")
        tapWhenReady(app.buttons["Send"])
        XCTAssertFalse(removals.firstMatch.exists)
        keep("sending a picture")
        XCTAssertTrue(app.staticTexts["Queued"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Picture"].exists)
        let sent = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Look at this'"))
        XCTAssertEqual(sent.count, 1, "Claude Code drops the blank line of a message with a picture")
        keep("queued picture")
    }

    func testAPictureOfAnEarlierMessageOpens() throws {
        try open("Settings redesign with a name long enough to wrap")
        let picture = app.buttons["Picture"]
        XCTAssertTrue(picture.waitForExistence(timeout: 8))
        app.scrollViews.firstMatch.swipeDown()
        keep("earlier picture")
        try openAndClose(picture, as: "opened earlier picture")
    }

    private func openAndClose(_ picture: XCUIElement, as name: String) throws {
        waitUntilHittable(picture)
        picture.tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        _ = app.images["never"].waitForExistence(timeout: 3)
        XCTAssertTrue(close.isHittable, "the button stays")
        keep(name)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        waitUntilHittable(picture)
        picture.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        app.images["Picture, Full Screen"].swipeDown(velocity: .fast)
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "a swipe down closes it")
        waitUntilHittable(picture)
    }

    private func waitUntilStill(_ element: XCUIElement) {
        var last = CGRect.null
        let isStill = NSPredicate { _, _ in
            defer { last = element.frame }
            return element.frame == last
        }
        wait(for: [expectation(for: isStill, evaluatedWith: nil)], timeout: 5)
    }

    private func waitUntilHittable(_ element: XCUIElement) {
        expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: element)
        waitForExpectations(timeout: 5)
    }

    func testARefusedMessageComesBack() throws {
        try open("Fix login")
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("Try again")
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["This agent has ended."].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Try again")
        keep("refused message")
    }

    func testAConversationSaysWhenAnotherAgentNeedsYou() throws {
        try open("Onboarding")
        let bar = app.buttons["Docs needs you, and 3 more"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        keep("another needs you")
        bar.tap()
        let next = app.buttons["Settings redesign with a name long enough to wrap needs you, and 2 more"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        keep("the one that waited longest")
        next.tap()
        let back = app.buttons["Docs needs you, and 2 more"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Go ahead"].waitForExistence(timeout: 5))
    }

    func testASuggestedReplyIsSentOnlyOnceItIsInTheField() throws {
        try open("Fix login")
        let suggestion = "Run the login tests again, then open the pull request"
        let use = app.buttons["Use the Suggestion"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields.firstMatch.placeholderValue, suggestion)
        XCTAssertFalse(app.buttons["Send"].exists)
        keep("suggested")
        tapWhenReady(use)
        XCTAssertEqual(app.textFields.firstMatch.value as? String, suggestion)
        XCTAssertTrue(use.waitForNonExistence(timeout: 2))
        tapWhenReady(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["This agent has ended."].waitForExistence(timeout: 5))
        keep("used")
    }

    func testAnAgentAtWorkTakesItsSuggestionAndStopsSomewhereElse() throws {
        try open("Linux build")
        let suggestion = "yes, ask the other agent to do it and tell me when it is done"
        let use = app.buttons["Use the Suggestion"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        let stop = app.buttons["Stop"]
        XCTAssertLessThan(
            stop.frame.maxY, app.textFields.firstMatch.frame.minY, "Stop is not where a suggestion is taken")
        keep("suggested at work")
        let place = use.frame
        tapWhenReady(use)
        XCTAssertEqual(app.textFields.firstMatch.value as? String, suggestion)
        XCTAssertEqual(app.buttons["Send"].frame.minX, place.minX)
        XCTAssertTrue(stop.isHittable)
        keep("suggestion used at work")
    }

    func testATapAnywhereInTheFieldOpensTheKeyboardWhileTheAgentWorks() throws {
        try open("Linux build")
        let use = app.buttons["Use the Suggestion"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        let text = app.textFields.firstMatch.frame.midX
        let end = use.frame
        for up in [60.0, 42, 26, 8] {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: text, dy: end.maxY - up)).tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 3), "a tap \(up) points above the field's end")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.3)).tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
        }
    }

    func testAnAgentWithoutMessagesOpensOnItsTerminal() throws {
        try open("Pick a color")
        XCTAssertTrue(app.staticTexts["Which color: red or blue?"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Show the Terminal"].exists)
        XCTAssertFalse(app.buttons["Show the Messages"].exists)
    }

    func testAFullScreenProgramIsDrawnWholeAndZooms() throws {
        try openMonitor()
        let screen = app.images["btop, Full Screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10))
        keep("whole")
        let width = screen.frame.width
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).doubleTap()
        let isLarger = expectation(
            for: NSPredicate { _, _ in MainActor.assumeIsolated { screen.frame.width > width * 1.3 } },
            evaluatedWith: nil)
        wait(for: [isLarger], timeout: 5)
        keep("close")
    }

    func testAFullScreenProgramIsFittedToThePhoneAndBack() throws {
        try openMonitor()
        let screen = app.images["btop, Full Screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10))
        let height = screen.frame.height
        app.buttons["Fit to This Phone"].tap()
        let back = app.buttons["Use the Mac's Size"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(becomes { screen.frame.height > height * 1.3 })
        keep("fitted")
        back.tap()
        XCTAssertTrue(becomes { screen.frame.height == height })
    }

    func testTheHeadingStartsAtOnePlaceForEveryAgent() throws {
        let starts = try ["Onboarding", "Docs", "Settings redesign with a name long enough to wrap"].map { name in
            try open(name)
            let heading = app.navigationBars.staticTexts[name]
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            keep("heading \(name.prefix(8))")
            let (start, end) = (heading.frame.minX, heading.frame.maxX)
            XCTAssertLessThan(end, app.frame.width - 60)
            XCTAssertGreaterThan(end - start, name.count > 20 ? 180 : CGFloat(name.count) * 6, "The name is cut short")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Show by Workspace"].waitForExistence(timeout: 5))
            return start
        }
        XCTAssertEqual(starts, Array(repeating: starts[0], count: 3))
    }

    private func openMonitor() throws {
        try connect()
        let processes = app.buttons["5 running"]
        XCTAssertTrue(processes.waitForExistence(timeout: 10))
        for _ in 0..<4 where !processes.isHittable { app.swipeUp() }
        processes.tap()
        app.swipeUp()
        keep("processes")
        app.staticTexts["btop"].tap()
    }

    private func becomes(_ isTrue: @escaping @MainActor () -> Bool) -> Bool {
        let change = expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated(isTrue) }, evaluatedWith: nil)
        return XCTWaiter().wait(for: [change], timeout: 6) == .completed
    }
}
