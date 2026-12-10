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

    func test_aListedAgentPassesItsOwnStatusWordThrough() throws {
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

            let got = try XCTUnwrap(panes(c).first)

            XCTAssertEqual(got.agent?.status, status, "\(state)")
            XCTAssertEqual(got.agent?.kind, kind, "\(state)")
            XCTAssertEqual(got.agent?.msg, "Reading x.swift")
            XCTAssertEqual(got.agent?.title, "Reviewing x.swift")
        }
    }

    func test_aListedAgentWithNoReportHasNoStatus() throws {
        let c = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        caller.delegate?.surface(caller, didPostNotification: TerminalNotification(title: "Claude Code", body: "Done"))
        drainMainQueue()

        let got = try XCTUnwrap(panes(c).first)

        XCTAssertEqual(got.token, try token(of: caller))
        XCTAssertNotNil(got.agent)
        XCTAssertNil(got.agent?.status)
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
