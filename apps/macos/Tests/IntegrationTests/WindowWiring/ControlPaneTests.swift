import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ControlPaneTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: LoadedConfig!
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private let originalPresence = WindowController.isPresent

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = LoadedConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        AppConfig.state.config = .builtIn
    }

    override func tearDownWithError() throws {
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        AppConfig.state.config = originalConfig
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
        ControlResponder(
            windows: { [unowned self] in controllers }, keyWindow: { [unowned self] in controllers.first })
    }

    private func send(
        _ cmd: ControlCommand, _ args: ControlArgs, from caller: ControlCaller? = nil
    ) throws -> ControlReply {
        var reply: ControlReply?
        responder.respond(
            to: ControlRequest(id: 1, cmd: cmd, args: args, caller: caller)
        ) { reply = $0 }
        return try XCTUnwrap(reply, "\(cmd.rawValue) never answered")
    }

    private struct AnsweredOK: Error {}

    private struct NotSplit: Error {
        let token: Int
    }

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

    private func split(_ c: WindowController, _ token: Int, _ direction: PaneDirection = .right) throws -> Int {
        let tab = try XCTUnwrap(c.pane(token: token)?.tab)
        guard case .opened(let opened)? = c.splitPane(token, in: tab, axis: direction.axis, command: nil, cwd: nil)
        else { throw NotSplit(token: token) }
        return opened
    }

    func test_closeRefusesABusyPaneWithoutForce_andAnotherPanesByName() throws {
        let c = makeWindow()
        let caller = try token(of: XCTUnwrap(spawned.first))
        let opened = PaneResult(pane: try split(c, caller))
        let busy = try surface(opened.pane)
        busy.isBusy = true
        busy.title = "htop"

        let refusal = try error(send(.paneClose, ControlArgs(pane: .token(opened.pane))))
        let dryRun = try error(send(.paneClose, ControlArgs(pane: .token(opened.pane), dryRun: true)))

        XCTAssertEqual(refusal.code, .refused)
        XCTAssertEqual(dryRun, refusal, "a dry run refuses as the close does")
        XCTAssertEqual(refusal.details?.panes.map(\.token), [opened.pane])
        XCTAssertEqual(refusal.details?.closesWindow, false)
        XCTAssertEqual(panes(c).count, 2)

        let byName = ControlArgs(force: true, pane: .name("review"))
        let asCaller = ControlCaller(pane: caller, cwd: nil)
        c.controlCoordinator.updateRecord(pane: opened.pane) { $0.name = "review" }
        XCTAssertEqual(
            try error(send(.paneClose, byName, from: asCaller)),
            ControlError(
                .refused,
                "You started no pane named review. Pane \(opened.pane) has that name. Name it by its address."))
        XCTAssertEqual(try send(.paneFocus, byName, from: asCaller).isSuccess, true)
        XCTAssertEqual(try send(.paneClose, ControlArgs(force: true, pane: .token(opened.pane))).isSuccess, true)
        XCTAssertEqual(panes(c).map(\.token), [caller])
        XCTAssertTrue(busy.terminated)

        let own = try split(c, caller)
        c.controlCoordinator.updateRecord(pane: own) {
            $0.name = "review"
            $0.parent = caller
        }
        XCTAssertEqual(try send(.paneClose, byName, from: asCaller).isSuccess, true)
        XCTAssertEqual(panes(c).map(\.token), [caller])
    }

    func test_closingAnAgentPane_closesTheFloatUnderItsDockedShell_andKeepsTheShell() throws {
        let c = makeWindow()
        let other = try token(of: XCTUnwrap(spawned.first))
        let agent = try split(c, other)
        let docked = try split(c, agent, .down)
        let tab = try XCTUnwrap(c.pane(token: agent)?.tab)
        c.attentionCoordinator.programLaunched(try XCTUnwrap(c.pane(token: agent)?.pane.surfaceID), "claude")
        c.controlCoordinator.updateRecord(pane: docked) {
            $0.parent = agent
            $0.outlivesParent = true
        }
        let float = try XCTUnwrap(c.openFloatPane(in: tab, running: nil, cwd: nil))
        c.controlCoordinator.updateRecord(pane: float) { $0.parent = docked }
        try surface(float).isBusy = true

        let refusal = try error(send(.paneClose, ControlArgs(pane: .token(agent))))
        XCTAssertEqual(refusal.details?.panes.map(\.token), [float])

        XCTAssertTrue(try send(.paneClose, ControlArgs(force: true, pane: .token(other))).isSuccess)
        drainMainQueue()
        XCTAssertNotNil(c.pane(token: float), "a close outside the float's lineage leaves it open")

        XCTAssertTrue(try send(.paneClose, ControlArgs(force: true, pane: .token(agent))).isSuccess)
        drainMainQueue()
        XCTAssertNil(c.pane(token: float))
        XCTAssertNotNil(c.pane(token: docked))
    }

    func test_closingAnIdlePaneKeepsFocusOnTheCaller() throws {
        let c = makeWindow()
        let caller = try XCTUnwrap(spawned.first)
        let opened = PaneResult(pane: try split(c, token(of: caller)))

        XCTAssertEqual(try send(.paneClose, ControlArgs(pane: .token(opened.pane), dryRun: true)).isSuccess, true)
        XCTAssertEqual(panes(c).count, 2, "a dry run closes nothing")
        XCTAssertEqual(try send(.paneClose, ControlArgs(pane: .token(opened.pane))).isSuccess, true)

        XCTAssertEqual(panes(c).map(\.token), [try token(of: caller)])
        XCTAssertTrue(c.window.firstResponder === caller.view)
        XCTAssertEqual(try surface(opened.pane).closer, .agent, "an agent's close never reads as the user's")
    }

    func test_aMoveAndAnArrange_answerTheNewLayout_andMoveFocusOnlyWhenAsked() throws {
        let c = makeWindow()
        let first = try token(of: XCTUnwrap(spawned.first))
        let second = try split(c, first)
        XCTAssertTrue(c.window.firstResponder === (try surface(first)).view)

        func layout(_ cmd: ControlCommand, _ args: ControlArgs) throws -> PaneLayoutResult {
            try XCTUnwrap(send(cmd, args).get() as? PaneLayoutResult)
        }
        let moved = try layout(.paneMove, ControlArgs(pane: .token(second), toward: .left))
        XCTAssertEqual(moved.panes.map(\.pane), [second, first])
        XCTAssertEqual(moved.tab, c.listing().workspaces.first?.tabs.first?.id)
        XCTAssertEqual(moved.panes.first?.bounds.x, 0)
        XCTAssertEqual(moved.panes.map(\.bounds), panes(c).compactMap(\.bounds))
        XCTAssertTrue(c.window.firstResponder === (try surface(first)).view, "a zen move took the user's focus")

        let flipped = try layout(
            .paneArrange, ControlArgs(focus: true, pane: .token(second), arrangement: .flipHorizontal))
        XCTAssertEqual(flipped.panes.map(\.pane), [first, second])
        XCTAssertTrue(c.window.firstResponder === (try surface(second)).view)
        XCTAssertEqual(
            try error(send(.paneMove, ControlArgs(pane: .token(second), toward: .right))).code, .refused)

        c.handle(.command(.movePaneLeft))
        XCTAssertEqual(panes(c).map(\.token), [second, first])
    }

    func test_anAgentsLayoutChangeLeavesTheUserTypingInFind() throws {
        let c = makeWindow()
        let first = try XCTUnwrap(spawned.first)
        let caller = try token(of: first)
        let second = try split(c, caller)
        first.selectionText = "needle"
        c.handle(.command(.searchSelection))
        func editor() -> NSTextView? {
            guard let editor = c.window.firstResponder as? NSTextView,
                editor.delegate as? NSTextField is FocusReportingField
            else { return nil }
            return editor
        }
        try XCTUnwrap(editor()).setSelectedRange(NSRange(location: 3, length: 0))

        XCTAssertTrue(try send(.paneMove, ControlArgs(pane: .token(second), toward: .left)).isSuccess)
        XCTAssertEqual(editor()?.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(try send(.paneClose, ControlArgs(pane: .token(second))).isSuccess)
        XCTAssertNotNil(editor(), "a close took the keyboard from the find field")
        c.window.contentView?.layoutSubtreeIfNeeded()
        _ = try split(c, caller)
        XCTAssertNotNil(editor(), "a split took the keyboard from the find field")
        XCTAssertTrue(c.search.isActive)
    }

    func test_aCloseWithNoTarget_closesTheCallersTabOrWorkspace_andNothingOutsideAPane() throws {
        let c = makeWindow()
        let callers = ControlCaller(pane: try token(of: XCTUnwrap(spawned.first)))
        c.handle(.command(.newTab))
        let front = try XCTUnwrap(panes(c).first?.token)
        XCTAssertNotEqual(front, callers.pane, "the caller's tab must sit behind the one showing")

        for cmd in [ControlCommand.tabClose, .workspaceClose, .paneClose] {
            for force in [nil, true] {
                XCTAssertEqual(try error(send(cmd, ControlArgs(force: force))).code, .badRequest)
            }
        }
        XCTAssertEqual(c.listing().workspaces.map(\.tabs.count), [2])

        XCTAssertTrue(try send(.tabClose, ControlArgs(), from: callers).isSuccess)
        XCTAssertEqual(c.listing().workspaces.map(\.tabs.count), [1])
        XCTAssertEqual(panes(c).map(\.token), [front])
    }

    func test_worktreeOpen_nestsItBehindTheView_thenFindsItFromAnotherWindow_andFocusShowsIt() async throws {
        let git = FakeRunner.install()
        let repo = URL(fileURLWithPath: "/zenterm-worktree-open/repo", isDirectory: true)
        let checkout = URL(fileURLWithPath: "/zenterm-worktree-open/feat-x")
        let byHand = URL(fileURLWithPath: "/zenterm-worktree-open/by-hand")
        let head = String(repeating: "1", count: 40)
        git.repo(at: repo)
        git.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([
                WorktreePorcelain.record(repo, head: head, branch: "main"),
                WorktreePorcelain.record(checkout, head: head, branch: "feat/x"),
                WorktreePorcelain.record(byHand, head: head, branch: "by-hand"),
            ]), in: repo)
        let entry = Workspace(title: "Repo", path: repo, tabs: [], env: [:])
        let front = makeWindow()
        let holder = makeWindow()
        _ = holder.workspacesCoordinator.openConfiguredWorkspace(entry)
        let showing = [front, holder].map(\.activeWorkspaceID)
        let removals = WorktreeRemovalTracker()
        var raised: [WindowController] = []
        let responder = ControlResponder(
            windows: { [front, holder] }, keyWindow: { front }, bringForward: { raised.append($0) },
            loadWorkspaces: { $0([entry]) }, worktreeRemovals: removals)
        func open(_ worktree: URL, focus: Bool) async throws -> ControlReply {
            var reply: ControlReply?
            responder.respond(
                to: ControlRequest(
                    id: 1, cmd: .worktreeOpen,
                    args: ControlArgs(workspace: repo.path, path: worktree.path, focus: focus))
            ) { reply = $0 }
            await waitUntil("worktree.open to answer") { reply != nil }
            return try XCTUnwrap(reply)
        }

        let first = try await open(checkout, focus: false)
        let opened = try XCTUnwrap(try first.get() as? WorkspaceResult)
        XCTAssertEqual(opened.window, ControlAddress.window(holder.windowID))
        XCTAssertEqual(opened.workspace.worktree?.parent, repo.path)
        XCTAssertEqual([front, holder].map(\.activeWorkspaceID), showing)
        XCTAssertTrue(raised.isEmpty)
        let counts = [front, holder].map(\.workspaces.count)

        let second = try await open(checkout, focus: true)
        let found = try XCTUnwrap(try second.get() as? WorkspaceResult)
        XCTAssertEqual([front, holder].map(\.workspaces.count), counts, "the open worktree was opened again")
        XCTAssertEqual(found.window, opened.window)
        XCTAssertEqual(found.workspace.tabs.map(\.id), opened.workspace.tabs.map(\.id))
        XCTAssertEqual(holder.configuredWorkspaceID(at: checkout), holder.activeWorkspaceID)
        XCTAssertEqual(front.activeWorkspaceID, showing[0])
        XCTAssertTrue(raised.count == 1 && raised.first === holder)

        _ = front.workspacesCoordinator.openUnconfiguredWorkspace(at: byHand)
        let third = try await open(byHand, focus: false)
        XCTAssertEqual(
            try XCTUnwrap(try third.get() as? WorkspaceResult).window, ControlAddress.window(front.windowID))
        XCTAssertEqual(
            holder.workspaces.count, counts[1], "a worktree open as an unconfigured workspace was opened again")

        removals.begin(checkout)
        let refused = try await open(checkout, focus: false)
        XCTAssertEqual(try error(refused).code, .failed)
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
