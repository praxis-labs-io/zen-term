import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class ControlPaneTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var raised: [WindowController] = []
    private let originalPresence = WindowController.isPresent
    private var terminalAddresses: [ObjectIdentifier: String] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(c)
        return c
    }

    private var responder: ControlResponder {
        var responder = ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
        responder.bringForward = { [unowned self] in raised.append($0) }
        responder.terminalAddress = { [unowned self] in terminalAddresses[ObjectIdentifier($0)] }
        return responder
    }

    private func send(
        _ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), from pane: Int? = nil, in folder: String? = nil
    ) throws -> ControlReply {
        var reply: ControlReply?
        responder.respond(
            to: ControlRequest(id: 1, cmd: cmd, args: args, caller: pane.map { ControlCaller(pane: $0, cwd: folder) })
        ) { reply = $0 }
        return try XCTUnwrap(reply, "\(cmd.rawValue) never answered")
    }

    private func result<P>(_ reply: ControlReply, as: P.Type) throws -> P {
        try XCTUnwrap(try reply.get() as? P, "\(reply)")
    }

    private struct AnsweredOK: Error {}

    private func error(_ reply: ControlReply) throws -> ControlError {
        guard case .failure(let error) = reply else {
            XCTFail("expected an error, got \(reply)")
            throw AnsweredOK()
        }
        return error
    }

    private func token(of surface: RecordingSurface) throws -> Int {
        try XCTUnwrap(surface.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func surface(_ token: Int) throws -> RecordingSurface {
        try XCTUnwrap(spawned.first { (try? self.token(of: $0)) == token })
    }

    private func panes(_ c: WindowController) -> [ListResult.Pane] {
        c.listing().workspaces.flatMap(\.tabs).filter(\.active).flatMap(\.panes)
    }

    func test_aBareCloseFromATokenNoLivePaneHolds_answersNotFoundAndClosesNothing() throws {
        let gone = makeWindow()
        let staleToken = try token(of: try XCTUnwrap(spawned.first))
        gone.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controllers.removeAll { $0 === gone }
        let c = makeWindow()
        let before = panes(c).map(\.token)

        XCTAssertEqual(try error(send(.paneClose, ControlArgs(force: true), from: staleToken)).code, .notFound)

        XCTAssertEqual(panes(c).map(\.token), before)
        XCTAssertFalse(before.contains(staleToken))
    }

    func test_splitFromAPaneLaunchesTheCommandBesideItAndLeavesFocusWhereItWas() throws {
        let c = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        let callerToken = try token(of: caller)
        XCTAssertTrue(c.window.firstResponder === caller.view)

        let opened = try result(
            send(.paneSplit, ControlArgs(cmd: "htop", dir: .right), from: callerToken), as: PaneResult.self)

        let new = try surface(opened.pane)
        XCTAssertTrue(new.lastConfig?.args.last?.contains("; htop; ") == true, "\(String(describing: new.lastConfig))")
        XCTAssertEqual(panes(c).map(\.token), [callerToken, opened.pane])
        XCTAssertTrue(c.focusedSurfaceForTesting === caller)
        XCTAssertTrue(c.window.firstResponder === caller.view, "the rebuild dropped the caller's keyboard focus")
        XCTAssertTrue(raised.isEmpty)
    }

    func test_splittingTheCallerStartsInItsOwnFolder_notTheOneItsPaneLastReported() throws {
        _ = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        caller.currentDirectory = URL(fileURLWithPath: "/tmp/reported")

        let opened = try result(
            send(.paneSplit, ControlArgs(dir: .right), from: try token(of: caller), in: "/tmp/worktree"),
            as: PaneResult.self)

        XCTAssertEqual(try surface(opened.pane).lastConfig?.workingDirectory?.path, "/tmp/worktree")
    }

    func test_splittingAnotherPaneStartsWhereThatPaneIs_notInTheCallersFolder() throws {
        _ = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        let other = try result(send(.paneSplit, ControlArgs(dir: .right), from: caller), as: PaneResult.self).pane
        try surface(other).currentDirectory = URL(fileURLWithPath: "/tmp/other")

        let opened = try result(
            send(.paneSplit, ControlArgs(pane: .token(other), dir: .down), from: caller, in: "/tmp/worktree"),
            as: PaneResult.self)

        XCTAssertEqual(try surface(opened.pane).lastConfig?.workingDirectory?.path, "/tmp/other")
    }

    func test_splitWithFocusMovesFocusToTheNewPane() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))

        let opened = try result(
            send(.paneSplit, ControlArgs(focus: true, dir: .down), from: caller), as: PaneResult.self)

        let new = try surface(opened.pane)
        XCTAssertTrue(c.focusedSurfaceForTesting === new)
        XCTAssertTrue(c.window.firstResponder === new.view)
        XCTAssertNil(new.lastConfig?.args.first { $0.contains(";") }, "a split without cmd runs a shell")
    }

    func test_aSplitInABackgroundTabLaysTheNewPaneOutAtItsShareOfTheCanvas() throws {
        let c = makeWindow()
        let showing = try XCTUnwrap(spawned.first)
        _ = try XCTUnwrap(c.openTab(in: XCTUnwrap(c.activeWorkspaceID), cwd: nil, command: nil))
        let background = try XCTUnwrap(spawned.last)
        XCTAssertNil(background.view.window)
        XCTAssertEqual(background.view.bounds.size, showing.view.bounds.size)

        let opened = try result(
            send(.paneSplit, ControlArgs(pane: .token(token(of: background)), dir: .right)), as: PaneResult.self)

        let new = try surface(opened.pane).view.bounds.size
        XCTAssertEqual(new.height, showing.view.bounds.height)
        XCTAssertGreaterThan(new.width, showing.view.bounds.width / 3)
        XCTAssertLessThan(new.width, showing.view.bounds.width / 2)
    }

    func test_splitWithAnAgentCommandIdentifiesTheAgentInList() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))

        let opened = try result(
            send(.paneSplit, ControlArgs(cmd: "claude", dir: .right), from: caller), as: PaneResult.self)

        XCTAssertEqual(panes(c).first { $0.token == opened.pane }?.agent?.name, "claude")
    }

    func test_splitInFocusModeIsRefusedAndOpensNothing() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        c.handle(.splitVertical)
        c.handle(.toggleZoom)
        let before = panes(c).count

        let refusal = try error(send(.paneSplit, ControlArgs(dir: .right), from: caller))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertTrue(refusal.message.contains("Focus Mode"), refusal.message)
        XCTAssertEqual(try error(send(.paneCanSplit, ControlArgs(dir: .right), from: caller)), refusal)
        XCTAssertEqual(panes(c).count, before)
    }

    func test_splitNeedsADirectionAndRefusesADrawer() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        c.handle(.toggleBottomDrawer)
        let drawer = try token(of: XCTUnwrap(spawned.last))

        XCTAssertEqual(try error(send(.paneSplit, from: caller)).code, .badRequest)
        XCTAssertEqual(try error(send(.paneSplit, ControlArgs(pane: .token(drawer), dir: .right))).code, .badRequest)
        XCTAssertEqual(try error(send(.paneSplit, ControlArgs(pane: 9999, dir: .right))).code, .notFound)
        for args in [ControlArgs(pane: .token(drawer), dir: .right), ControlArgs(pane: 9999, dir: .right)] {
            XCTAssertEqual(try error(send(.paneCanSplit, args)), try error(send(.paneSplit, args)))
        }
        XCTAssertEqual(try send(.paneCanSplit, ControlArgs(dir: .right), from: caller).isSuccess, true)
        XCTAssertEqual(spawned.count, 2, "pane.can_split opened a pane")
    }

    func test_focusRevealsAPaneInABackgroundTab_byItsTokenOrItsTerminalAddress() throws {
        let c = makeWindow()
        let first = try XCTUnwrap(c.activeTabIDForTesting)
        let target = try token(of: XCTUnwrap(spawned.first))
        c.newTabForTesting()
        XCTAssertNotEqual(c.activeTabIDForTesting, first)

        XCTAssertEqual(try send(.paneFocus, ControlArgs(pane: .token(target))).isSuccess, true)

        XCTAssertEqual(c.activeTabIDForTesting, first)
        XCTAssertTrue(c.focusedSurfaceForTesting === (try surface(target)))

        terminalAddresses[ObjectIdentifier(try surface(target))] = "air/t7"
        c.newTabForTesting()
        XCTAssertEqual(try send(.paneFocus, ControlArgs(pane: ControlAddress.Pane("air/t7"))).isSuccess, true)
        XCTAssertEqual(c.activeTabIDForTesting, first, "an adopted pane was not found by its terminal address")

        let named = try token(of: XCTUnwrap(spawned.last))
        c.updateRecord(pane: named) { $0.name = "air/t7" }
        let refusal = try error(send(.paneFocus, ControlArgs(pane: ControlAddress.Pane("air/t7"))))
        XCTAssertEqual(refusal.code, .ambiguous, "a name and a terminal address of two panes picked one")
        XCTAssertTrue(refusal.message.contains("\(named)") && refusal.message.contains("\(target)"), refusal.message)
    }

    func test_focusOpensAndFocusesADrawer() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        c.handle(.toggleBottomDrawer)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.activeTabIDForTesting)))
        tab.focusActivePane()
        XCTAssertFalse(tab.overlayState.isBottomOpen)

        XCTAssertEqual(try send(.paneFocus, ControlArgs(pane: .token(token(of: drawer)))).isSuccess, true)

        XCTAssertTrue(tab.overlayState.isBottomOpen)
        XCTAssertTrue(c.window.firstResponder === drawer.view)
    }

    func test_closeRefusesABusyPaneWithoutForce() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        let opened = try result(send(.paneSplit, ControlArgs(dir: .right), from: caller), as: PaneResult.self)
        let busy = try surface(opened.pane)
        busy.isBusy = true
        busy.title = "htop"

        let refusal = try error(send(.paneClose, ControlArgs(pane: .token(opened.pane))))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.panes.map(\.token), [opened.pane])
        XCTAssertEqual(refusal.details?.closesWindow, false)
        XCTAssertEqual(panes(c).count, 2)

        XCTAssertEqual(try send(.paneClose, ControlArgs(force: true, pane: .token(opened.pane))).isSuccess, true)
        XCTAssertEqual(panes(c).map(\.token), [caller])
        XCTAssertTrue(busy.terminated)
    }

    func test_closingAnIdlePaneKeepsFocusOnTheCaller() throws {
        let c = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        let opened = try result(
            send(.paneSplit, ControlArgs(dir: .right), from: token(of: caller)), as: PaneResult.self)

        XCTAssertEqual(try send(.paneClose, ControlArgs(pane: .token(opened.pane))).isSuccess, true)

        XCTAssertEqual(panes(c).map(\.token), [try token(of: caller)])
        XCTAssertTrue(c.window.firstResponder === caller.view)
    }

    func test_closingTheLastPaneClosesItsTabUnderTheTabRule() throws {
        let c = makeWindow()
        let only = try token(of: XCTUnwrap(spawned.first))

        let refusal = try error(send(.paneClose, ControlArgs(pane: .token(only))))
        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(refusal.details?.closesWindow, true, "the window's last tab")

        c.newTabForTesting()
        let tabs = c.tabOrderForTesting.count
        XCTAssertEqual(try send(.paneClose, ControlArgs(pane: .token(only))).isSuccess, true)
        XCTAssertEqual(c.tabOrderForTesting.count, tabs - 1)
    }

    func test_closeLeavesADrawerAlone() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        let drawer = try token(of: XCTUnwrap(spawned.last))

        XCTAssertEqual(try error(send(.paneClose, ControlArgs(pane: .token(drawer)))).code, .badRequest)
    }

    func test_sendPastesTheTextAndSubmitsOnceAfterIt() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)

        XCTAssertEqual(
            try send(.paneSend, ControlArgs(text: "echo a\necho b", enter: true), from: token(of: target)).isSuccess,
            true)
        XCTAssertEqual(target.inputs, [.paste("echo a\necho b"), .submit])

        XCTAssertEqual(try send(.paneSend, ControlArgs(text: "ls"), from: token(of: target)).isSuccess, true)
        XCTAssertEqual(target.inputs.last, .paste("ls"))
        XCTAssertEqual(target.inputs.count, 3)

        XCTAssertEqual(try error(send(.paneSend, from: token(of: target))).code, .badRequest)
    }

    func test_sendReachesADrawerByItsToken() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)

        XCTAssertEqual(try send(.paneSend, ControlArgs(pane: .token(token(of: drawer)), text: "top")).isSuccess, true)
        XCTAssertEqual(drawer.inputs, [.paste("top")])
    }

    func test_keysPressEachNamedKeyInOrderRatherThanPasting() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)

        let reply = try send(
            .paneKeys, ControlArgs(pane: .token(token(of: target)), keys: ["down", "enter", "ctrl-c"]))

        XCTAssertEqual(reply.isSuccess, true, "\(reply)")
        let expected = try ["down", "enter", "ctrl-c"].map {
            try XCTUnwrap(PaneKey(name: $0).flatMap(TerminalKey.init(paneKey:)))
        }
        XCTAssertEqual(target.inputs, expected.map(RecordingSurface.Input.press))
    }

    func test_anUnknownKeyIsABadRequestNamingItAndPressesNothing() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)

        let refusal = try error(send(.paneKeys, ControlArgs(pane: .token(token(of: target)), keys: ["down", "hyper"])))

        XCTAssertEqual(refusal.code, .badRequest)
        XCTAssertTrue(refusal.message.hasPrefix("There is no key named hyper."), refusal.message)
        XCTAssertEqual(target.inputs, [])
        XCTAssertEqual(
            try error(send(.paneKeys, ControlArgs(pane: .token(token(of: target)), keys: []))).code, .badRequest)
    }

    func test_interruptingAnAgentPressesEscapeAndSignalsNothing() throws {
        _ = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        let opened = try result(
            send(.paneSplit, ControlArgs(cmd: "claude", dir: .right), from: caller), as: PaneResult.self)
        try surface(opened.pane).foreground = .job("claude")

        XCTAssertEqual(try send(.paneInterrupt, ControlArgs(pane: .token(opened.pane))).isSuccess, true)

        XCTAssertEqual(try surface(opened.pane).inputs, [.press(.escape)])
        XCTAssertEqual(try surface(opened.pane).interruptCount, 0)
    }

    func test_interruptingAPlainProgramAsksItsTerminalToInterruptItAndPressesNothing() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        target.foreground = .job("sleep", "30")

        XCTAssertEqual(try send(.paneInterrupt, from: token(of: target)).isSuccess, true)

        XCTAssertEqual(target.interruptCount, 1)
        XCTAssertEqual(target.inputs, [])
    }

    func test_interruptingAPaneWhoseTerminalCannotBeInterruptedFails() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        target.interruptSucceeds = false

        let failure = try error(send(.paneInterrupt, from: token(of: target)))

        XCTAssertEqual(failure.code, .failed)
        XCTAssertEqual(failure.message, "Pane \(try token(of: target))'s foreground process could not be interrupted.")
    }

    func test_readReturnsTheViewportWithoutTrailingBlankRows() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        target.rows[12] = "   "

        let read = try result(send(.paneRead, from: token(of: target)), as: PaneText.self)

        XCTAssertEqual(read.text, target.rows[0...11].joined(separator: "\n"))
    }

    func test_readLinesReturnsTheTailIncludingScrollback() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        target.scrollback = (1...5000).map(String.init)
        target.rows = []

        let read = try result(send(.paneRead, ControlArgs(lines: 100), from: token(of: target)), as: PaneText.self)

        XCTAssertEqual(read.text, (4901...5000).map(String.init).joined(separator: "\n"))
        XCTAssertEqual(try error(send(.paneRead, ControlArgs(lines: 0), from: token(of: target))).code, .badRequest)
    }

    func test_readSinceTaskReadsFromTheLastSendWithEnter_andTheNextSendMovesIt() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        let pane = try token(of: target)
        target.rows = ["before"] + Array(repeating: "", count: 23)
        XCTAssertEqual(try error(send(.paneRead, ControlArgs(pane: .token(pane), since: .task))).code, .failed)

        _ = try send(.paneSend, ControlArgs(pane: .token(pane), text: "first", enter: true))
        target.rows[1...2] = ["first", "out 1"]
        let first = try result(send(.paneRead, ControlArgs(pane: .token(pane), since: .task)), as: PaneText.self)
        XCTAssertEqual(first, PaneText(text: "first\nout 1", truncated: false))

        _ = try send(.paneSend, ControlArgs(pane: .token(pane), text: "second", enter: true))
        target.rows[3...4] = ["second", "out 2"]
        let second = try result(send(.paneRead, ControlArgs(pane: .token(pane), since: .task)), as: PaneText.self)
        XCTAssertEqual(second.text, "second\nout 2")
        XCTAssertEqual(target.recordingGrid.liveMarks, 1, "the second send replaced the first mark")

        _ = try send(.paneSend, ControlArgs(pane: .token(pane), text: "typed"))
        XCTAssertEqual(
            try result(send(.paneRead, ControlArgs(pane: .token(pane), since: .task)), as: PaneText.self).text,
            "second\nout 2", "a send without enter leaves the mark")
        XCTAssertEqual(
            try error(send(.paneRead, ControlArgs(pane: .token(pane), lines: 5, since: .task))).code, .badRequest)
    }

    func test_closingAPaneFreesItsTaskMark() throws {
        _ = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        let opened = try result(send(.paneSplit, ControlArgs(dir: .right), from: caller), as: PaneResult.self).pane
        let target = try XCTUnwrap(spawned.last)
        _ = try send(.paneSend, ControlArgs(pane: .token(opened), text: "go", enter: true))
        XCTAssertEqual(target.recordingGrid.liveMarks, 1)

        XCTAssertEqual(try send(.paneClose, ControlArgs(pane: .token(opened))).isSuccess, true)

        XCTAssertEqual(target.recordingGrid.liveMarks, 0)
    }

    func test_aScreenThatCannotBeReadAnswersFailedRatherThanEmptyText() throws {
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        target.screenIsUnreadable = true

        let lines = try error(send(.paneRead, ControlArgs(lines: 100), from: token(of: target)))
        XCTAssertEqual(lines.code, .failed)
        XCTAssertEqual(lines.message, "Pane \(try token(of: target)) could not be read.")

        target.cellMetrics = nil
        XCTAssertEqual(try error(send(.paneRead, from: token(of: target))).code, .failed)
    }

    func test_sendToAPaneWhoseShellFailedToStart_failsSayingItHasNotStarted() throws {
        let failing = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = {
            let surface = failing?() as? RecordingSurface
            surface?.failOnStart = true
            return surface ?? RecordingSurface()
        }
        _ = makeWindow()
        let target = try XCTUnwrap(spawned.first)
        let pane = try token(of: target)

        let refusal = try error(send(.paneSend, ControlArgs(text: "ls", enter: true), from: pane))

        XCTAssertEqual(refusal.code, .failed)
        XCTAssertEqual(refusal.message, "Pane \(pane) has not started.")
        XCTAssertEqual(target.inputs, [])
    }

    func test_withoutACallerAPaneCommandActsOnTheKeyWindowsFocusedPane() throws {
        _ = makeWindow()
        let focused = try XCTUnwrap(spawned.first)

        XCTAssertEqual(try send(.paneSend, ControlArgs(text: "pwd")).isSuccess, true)

        XCTAssertEqual(focused.inputs, [.paste("pwd")])
    }

    func test_getPassesTheAgentsOwnStatusWordThrough_inTheShapeListUses() throws {
        let c = makeWindow()
        let agent = try XCTUnwrap(spawned.first)
        let cases: [(TerminalProgramStatus.State, ListResult.AgentStatus, ListResult.AgentNeed?)] = [
            (.working, .working, nil), (.blocked(.permission), .blocked, .permission),
            (.blocked(.auth), .blocked, .auth),
            (.blocked(nil), .blocked, nil), (.done, .done, nil), (.failed, .error, nil), (.idle, .idle, nil),
        ]
        for (state, status, kind) in cases {
            agent.delegate?.surface(
                agent,
                programStatusDidChange: TerminalProgramStatus(
                    state: state, app: "claude-code", message: "Reading x.swift", title: "Reviewing x.swift"))
            drainMainQueue()

            let got = try result(
                send(.paneGet, ControlArgs(pane: .token(try token(of: agent)))), as: ListResult.Pane.self)

            XCTAssertEqual(got.agent?.status, status, "\(state)")
            XCTAssertEqual(got.agent?.kind, kind, "\(state)")
            XCTAssertEqual(got.agent?.msg, "Reading x.swift")
            XCTAssertEqual(got.agent?.title, "Reviewing x.swift")
            XCTAssertEqual([got], panes(c), "pane.get and list must report a pane the same way")
        }
    }

    func test_getWithoutAPane_reportsTheCaller_andAnAgentWithNoReportHasNoStatus() throws {
        _ = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        caller.delegate?.surface(caller, didPostNotification: TerminalNotification(title: "Claude Code", body: "Done"))
        drainMainQueue()

        let got = try result(send(.paneGet, from: try token(of: caller)), as: ListResult.Pane.self)

        XCTAssertEqual(got.token, try token(of: caller))
        XCTAssertNotNil(got.agent)
        XCTAssertNil(got.agent?.status)
        XCTAssertEqual(try error(send(.paneGet, ControlArgs(pane: 9999))).code, .notFound)
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
