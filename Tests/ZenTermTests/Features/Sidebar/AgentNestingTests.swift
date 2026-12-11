import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class AgentNestingTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var spawned: [RecordingSurface] = []

    private struct Pane {
        let token: Int
        let id: SurfaceID
        let surface: RecordingSurface
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
        WindowController.isPresent = { _ in true }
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
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        controllers.append(c)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func responder(_ c: WindowController) -> ControlResponder {
        ControlResponder(windows: { [c] in [c] }, keyWindow: { [c] in c })
    }

    private func pane(_ token: Int, in c: WindowController) throws -> Pane {
        let id = try XCTUnwrap(c.pane(token: token)?.pane.surfaceID)
        let surface = try XCTUnwrap(
            spawned.first { $0.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init) == token })
        return Pane(token: token, id: id, surface: surface)
    }

    private func rootPane(_ c: WindowController) throws -> Pane {
        let token = try XCTUnwrap(spawned.first?.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
        return try pane(token, in: c)
    }

    private func rootAgent(_ c: WindowController) throws -> Pane {
        let root = try rootPane(c)
        report(.working, from: root)
        return root
    }

    private func run(
        _ cmd: String, from parent: Pane?, outlivesParent: Bool = false, split: PaneDirection? = nil,
        float: Bool? = nil, in c: WindowController
    ) throws -> Pane {
        let program = PaneProgram(command: cmd)
        let floats = float ?? (parent.map { c.runsAgent($0.id) } == true && !outlivesParent)
        let token: Int
        if let split, let parent, let tab = c.pane(token: parent.token)?.tab {
            let result = c.splitPane(parent.token, in: tab, axis: split.axis, command: program, cwd: nil)
            guard case .opened(let opened)? = result else {
                return try XCTUnwrap(nil, "no split: \(String(describing: result))")
            }
            token = opened
        } else if floats, let parent, let tab = c.pane(token: parent.token)?.tab {
            token = try XCTUnwrap(c.openFloatPane(in: tab, running: program, cwd: nil))
        } else {
            let tab = try XCTUnwrap(c.openTab(in: c.activeWorkspaceID, cwd: nil, command: program))
            token = try XCTUnwrap(c.firstPaneToken(of: tab))
        }
        c.updateRecord(pane: token) {
            $0.parent = parent?.token
            $0.outlivesParent = outlivesParent
        }
        drainMainQueue()
        return try pane(token, in: c)
    }

    private func report(_ state: TerminalProgramStatus.State, from pane: Pane) {
        pane.surface.delegate?.surface(
            pane.surface, programStatusDidChange: TerminalProgramStatus(state: state, app: "claude"))
        drainMainQueue()
    }

    private func rows(_ c: WindowController) -> [SidebarAgentRow] {
        c.sidebarForTesting.view.agentRowsForTesting
    }

    private func items(_ c: WindowController) -> [SidebarAgentItem] {
        rows(c).compactMap(\.itemForTesting)
    }

    private func row(of pane: Pane, in c: WindowController) throws -> SidebarAgentRow {
        try XCTUnwrap(rows(c).first { $0.itemForTesting?.id == pane.id }, "no row for pane \(pane.token)")
    }

    private func click(_ row: NSView) throws { try sendClick(to: row) }

    func test_aChildPaneListsNestedUnderTheAgentThatStartedIt() throws {
        let c = makeWindow()
        let root = try rootAgent(c)

        let helper = try run("claude", from: root, in: c)
        let process = try run("htop", from: root, in: c)

        XCTAssertEqual(items(c).map(\.id), [root.id, helper.id, process.id])
        XCTAssertEqual(items(c).map(\.role), [.agent, .helper, .process])
        let parentRow = try row(of: root, in: c)
        XCTAssertEqual(parentRow.nestingLevelForTesting, 0)
        XCTAssertEqual(parentRow.leadingProcessForTesting?.name, "Claude Code", "a top-level agent leads with its chip")
        XCTAssertNotNil(parentRow.processBadgeForTesting, "the row draws no chip for its agent")
        let helperRow = try row(of: helper, in: c)
        XCTAssertEqual(helperRow.nestingLevelForTesting, 1)
        XCTAssertEqual(helperRow.leadingProcessForTesting?.name, "Claude Code", "a helper leads with its agent's chip")
        XCTAssertEqual(helperRow.processBadgeForTesting?.process.name, "Claude Code")
        XCTAssertTrue(helperRow.showsStateForTesting, "a helper agent shows its own state")
        let processRow = try row(of: process, in: c)
        XCTAssertEqual(processRow.nestingLevelForTesting, 1)
        XCTAssertEqual(processRow.processBadgeForTesting?.process, .shell, "a process at its prompt shows the shell")
        XCTAssertFalse(processRow.showsStateForTesting, "a process row shows a state")
    }

    func test_aHelperLeadsWithItsAgentsMark_elseTheRobot() throws {
        let c = makeWindow()
        let root = try rootAgent(c)

        let codex = try run("codex", from: root, in: c)
        let unmarked = try run("aider", from: root, in: c)
        unmarked.surface.delegate?.surface(
            unmarked.surface, programStatusDidChange: TerminalProgramStatus(state: .working, app: "aider"))
        drainMainQueue()

        XCTAssertEqual(try row(of: codex, in: c).leadingProcessForTesting?.name, "Codex")
        XCTAssertEqual(try row(of: unmarked, in: c).itemForTesting?.role, .helper, "precondition: aider is an agent")
        XCTAssertEqual(try row(of: unmarked, in: c).leadingProcessForTesting, .unknownAgent)
        let promoted = try run("aider", from: nil, in: c)
        promoted.surface.delegate?.surface(
            promoted.surface, programStatusDidChange: TerminalProgramStatus(state: .working, app: "aider"))
        drainMainQueue()
        XCTAssertEqual(try row(of: promoted, in: c).itemForTesting?.role, .agent, "precondition")
        XCTAssertEqual(
            try row(of: promoted, in: c).leadingProcessForTesting, .unknownAgent,
            "an agent with no mark leads with the robot, never a blank column")
    }

    func test_aProcessRowsChip_followsItsProgram_inAPaneNoTabChipShows() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let process = try run("htop", from: root, split: .right, in: c)
        let place = try XCTUnwrap(c.pane(token: root.token))
        c.focus(root.id, in: place.tab)
        XCTAssertEqual(try XCTUnwrap(c.pane(token: process.token)).tab, place.tab, "precondition: one tab")
        XCTAssertEqual(try row(of: process, in: c).processBadgeForTesting?.process, .shell, "precondition")

        process.surface.foreground = .job("htop", "30")
        c.pollTitlesForTesting()

        XCTAssertEqual(try row(of: process, in: c).processBadgeForTesting?.process.name, "htop")

        process.surface.foreground = ForegroundProgram(pid: 1, name: "launchd")
        c.pollTitlesForTesting()
        XCTAssertEqual(
            try row(of: process, in: c).processBadgeForTesting?.process, .shell,
            "a program whose machine would not show its arguments reads as the shell")
    }

    func test_theDetailLine_namesTheWorkspaceAlone() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let unmarked = try run("aider", from: nil, in: c)
        unmarked.surface.delegate?.surface(
            unmarked.surface, programStatusDidChange: TerminalProgramStatus(state: .working, app: "aider"))
        drainMainQueue()

        func lines(of row: NSView) -> [String] {
            func labels(_ view: NSView) -> [NSTextField] {
                view.subviews.flatMap { (($0 as? NSTextField).map { [$0] } ?? []) + labels($0) }
            }
            return labels(row).map(\.stringValue)
        }
        let workspace = try XCTUnwrap(c.workspaceNamesForTesting.first)
        let title = try row(of: root, in: c).summaryTextForTesting
        XCTAssertEqual(
            lines(of: try row(of: root, in: c)).filter { $0 != title }, [workspace],
            "a marked agent's chip already names it, so its detail is the workspace alone")
        XCTAssertEqual(
            try row(of: unmarked, in: c).summaryTextForTesting, "aider", "precondition: an untitled agent is its name")
        XCTAssertEqual(
            lines(of: try row(of: unmarked, in: c)), ["aider", workspace],
            "a title that is already the name is not said again under it")

        unmarked.surface.delegate?.surface(
            unmarked.surface,
            programStatusDidChange: TerminalProgramStatus(state: .working, app: "aider", title: "Fix login"))
        drainMainQueue()
        XCTAssertEqual(
            lines(of: try row(of: unmarked, in: c)), ["Fix login", workspace],
            "the second line is the workspace alone, never the agent's name")
        XCTAssertTrue(
            (try row(of: unmarked, in: c).accessibilityValue() as? String)?.hasPrefix("aider, ") == true,
            "VoiceOver names an agent its robot chip cannot")
    }

    func test_aRowSpeaksTheProgramItsChipShows_unlessTheTitleAlreadyIsIt() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let editor = try run("nvim", from: root, in: c)
        editor.surface.foreground = .job("nvim", "30")
        c.pollTitlesForTesting()
        let spoken = try row(of: editor, in: c).accessibilityValue() as? String
        XCTAssertEqual(spoken?.hasPrefix("Neovim"), true, "VoiceOver hears the program, got \(spoken ?? "nothing")")

        let unmarked = try run("aider", from: nil, in: c)
        unmarked.surface.delegate?.surface(
            unmarked.surface, programStatusDidChange: TerminalProgramStatus(state: .working, app: "aider"))
        drainMainQueue()
        XCTAssertFalse(
            (try row(of: unmarked, in: c).accessibilityValue() as? String ?? "").contains("Agent"),
            "the generic chip names no agent, so it says nothing")
    }

    func test_everyAgentMarkDrawsInItsRow_neverAnSFSymbolOfTheSameName() {
        for agent in ["claude", "codex", "gemini", "copilot", "opencode", "pi", "ollama", "aider"] {
            let mark = ProcessIcon.forAgent(agent).mark
            XCTAssertNil(
                NSImage(systemSymbolName: mark, accessibilityDescription: nil),
                "\(mark) names an SF Symbol, which the row would draw in its place")
            XCTAssertNotNil(IconCatalog.image(mark), "\(agent)'s mark does not draw")
        }
    }

    func test_aFamilySortsByItsMostUrgentMember_whileEachDotSpeaksForItsOwnRow() throws {
        let c = makeWindow()
        let first = try rootAgent(c)
        let second = try run("claude", from: nil, in: c)
        let helper = try run("claude", from: second, in: c)
        XCTAssertEqual(items(c).map(\.id), [first.id, second.id, helper.id], "precondition: working sorts first")

        report(.blocked(.permission), from: helper)

        XCTAssertEqual(items(c).map(\.id), [second.id, helper.id, first.id])
        XCTAssertEqual(try row(of: helper, in: c).dotForTesting.state, .blocked)
        XCTAssertNotEqual(try row(of: second, in: c).dotForTesting.state, .blocked, "the parent took its helper's dot")
    }

    func test_clickingAChildRowOpensItsTab() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let helper = try run("claude", from: root, float: false, in: c)
        let showing = c.activeTabIDForTesting

        try click(try row(of: helper, in: c))

        XCTAssertNotEqual(c.activeTabIDForTesting, showing)
        XCTAssertEqual(c.activeTabIDForTesting, c.pane(token: helper.token)?.tab)
        XCTAssertEqual(c.focusedSurfaceIDForTesting, helper.id)
    }

    func test_clickingAFloatsRowRevealsItsTab_andShowsTheFloat() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let helper = try run("claude", from: root, in: c)
        let ownTab = try XCTUnwrap(c.pane(token: helper.token)?.tab)
        XCTAssertEqual(c.pane(token: helper.token)?.pane.location, .float, "precondition: an agent's run is a float")
        c.newTabForTesting()
        XCTAssertNotEqual(c.activeTabIDForTesting, ownTab, "precondition: another tab shows")

        try click(try row(of: helper, in: c))

        XCTAssertEqual(c.activeTabIDForTesting, ownTab)
        XCTAssertTrue(c.floatsForTesting.shownSurface === helper.surface)
    }

    func test_aKeptFloatKeepsItsRowAfterItsProgramEnds_whileItsAgentLives() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let process = try run("make", from: root, in: c)
        let helper = try run("claude", from: root, in: c)
        process.surface.isBusy = true
        c.trackAgentExitsForTesting()

        process.surface.isBusy = false
        process.surface.delegate?.surface(
            process.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        helper.surface.delegate?.surface(
            helper.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()
        c.trackAgentExitsForTesting()

        XCTAssertNotNil(c.pane(token: process.token), "precondition: the kept float is still open")
        XCTAssertEqual(Set(items(c).map(\.id)), [root.id, process.id, helper.id])
    }

    func test_nextWaitingAgentStepsPastTheFloatShowing() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let first = try run("claude", from: root, in: c)
        let second = try run("claude", from: root, in: c)
        for helper in [first, second] { report(.blocked(.permission), from: helper) }
        try click(try row(of: first, in: c))
        XCTAssertTrue(c.floatsForTesting.shownSurface === first.surface, "precondition")

        c.handle(.nextWaitingAgent)

        XCTAssertTrue(c.floatsForTesting.shownSurface === second.surface)
    }

    func test_aProcessRunFromAPlainShell_isNotListed() throws {
        let c = makeWindow()
        let shell = try rootPane(c)

        let process = try run("htop", from: shell, in: c)

        XCTAssertNotNil(c.pane(token: process.token), "precondition: the process pane is open")
        XCTAssertEqual(items(c).map(\.id), [], "no agent owns it, so the agent queue does not list it")
    }

    func test_aProcessAnAgentStartedThroughAShellPane_nestsUnderTheAgent() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let shell = try run("zsh", from: root, in: c)

        let process = try run("htop", from: shell, in: c)

        XCTAssertEqual(items(c).map(\.id), [root.id, shell.id, process.id])
        XCTAssertEqual(items(c).map(\.role), [.agent, .process, .process])
        XCTAssertEqual(rows(c).map(\.nestingLevelForTesting), [0, 1, 1], "a shell is no agent to nest under")
    }

    func test_whenTheParentAgentLeaves_itsHelperListsTopLevel_andItsProcessIsNotListed() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let helper = try run("claude", from: root, float: false, in: c)
        let process = try run("htop", from: root, float: false, in: c)

        root.surface.delegate?.surface(
            root.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()

        XCTAssertNil(rows(c).first { $0.itemForTesting?.id == root.id }, "precondition: the parent left")
        XCTAssertNotNil(c.pane(token: process.token), "precondition: the process pane is still open")
        XCTAssertEqual(items(c).map(\.id), [helper.id], "a process whose agent is gone is not listed")
        XCTAssertEqual(try row(of: helper, in: c).itemForTesting?.role, .agent)
    }

    func test_whenTheParentPaneCloses_childrenThatOutliveItBecomeTopLevelRows() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let parent = try run("claude", from: root, in: c)
        let child = try run("claude", from: parent, outlivesParent: true, in: c)
        XCTAssertEqual(try row(of: child, in: c).itemForTesting?.role, .helper, "precondition")

        responder(c).respond(
            to: ControlRequest(id: 2, cmd: .paneClose, args: ControlArgs(pane: .token(parent.token)), caller: nil)
        ) { _ in }
        drainMainQueue()

        XCTAssertNil(rows(c).first { $0.itemForTesting?.id == parent.id }, "precondition: the parent closed")
        XCTAssertEqual(items(c).map(\.id), [root.id, child.id])
        XCTAssertEqual(try row(of: child, in: c).itemForTesting?.role, .agent)
    }

    func test_aProcessRowLeavesWhenItsProcessExits() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let process = try run("htop", from: root, in: c)
        XCTAssertNotNil(rows(c).first { $0.itemForTesting?.id == process.id }, "precondition")

        process.surface.delegate?.surface(
            process.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        process.surface.delegate?.surfaceDidExit(process.surface, code: 0)

        waitUntil(items(c).map(\.id) == [root.id], "the row to leave once the pane closes")
    }

    func test_aKeptProcessRowInATabLeavesWhenItsProcessFallsIdle() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let process = try run("htop", from: root, float: false, in: c)
        process.surface.isBusy = true
        c.trackAgentExitsForTesting()
        XCTAssertNotNil(rows(c).first { $0.itemForTesting?.id == process.id }, "precondition")

        process.surface.isBusy = false
        c.trackAgentExitsForTesting()

        XCTAssertEqual(items(c).map(\.id), [root.id])
        XCTAssertNotNil(c.pane(token: process.token), "precondition: the kept pane is still open")
    }

    func test_aKeptProcessInATabThatFinishesBetweenPolls_leavesOnItsFinishMark() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let process = try run("make", from: root, float: false, in: c)
        XCTAssertNotNil(rows(c).first { $0.itemForTesting?.id == process.id }, "precondition")

        process.surface.delegate?.surface(
            process.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()
        c.trackAgentExitsForTesting()

        XCTAssertEqual(items(c).map(\.id), [root.id], "a process never seen busy stayed listed")
        XCTAssertNotNil(c.pane(token: process.token), "precondition: the kept pane is still open")
    }

    func test_aHiddenProcessThatFinished_staysGone_whenItsParentBecomesAnAgent() throws {
        let c = makeWindow()
        let shell = try rootPane(c)
        let process = try run("make", from: shell, in: c)
        XCTAssertEqual(items(c).map(\.id), [], "precondition: no agent owns it yet")

        process.surface.delegate?.surface(
            process.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()
        report(.working, from: shell)
        c.trackAgentExitsForTesting()

        XCTAssertNotNil(c.pane(token: process.token), "precondition: the kept pane is still open")
        XCTAssertEqual(items(c).map(\.id), [shell.id], "a finished process came back as a live row")
    }

    func test_aKeptHelperInATabWhoseAgentLeftIsNotListedAsAProcess() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let helper = try run("claude", from: root, float: false, in: c)

        helper.surface.delegate?.surface(
            helper.surface, commandDidFinish: TerminalCommandResult(exitCode: 0, duration: 1))
        drainMainQueue()

        XCTAssertEqual(items(c).map(\.id), [root.id])
    }

    func test_whatAHelperStartsListsUnderThatHelper_oneLevelDeeper() throws {
        let c = makeWindow()
        let root = try rootAgent(c)
        let helper = try run("claude", from: root, in: c)
        report(.working, from: helper)
        let sibling = try run("htop", from: root, in: c)
        let helpersProcess = try run("htop", from: helper, in: c)
        let helpersHelper = try run("claude", from: helper, in: c)

        XCTAssertEqual(items(c).map(\.id), [root.id, helper.id, helpersProcess.id, helpersHelper.id, sibling.id])
        XCTAssertEqual(items(c).map(\.role), [.agent, .helper, .process, .helper, .process])
        XCTAssertEqual(rows(c).map(\.nestingLevelForTesting), [0, 1, 2, 2, 1])
        let helperTitle = try XCTUnwrap(try row(of: helper, in: c).itemForTesting?.summary)
        let spoken = try row(of: helpersProcess, in: c).accessibilityValue() as? String
        XCTAssertTrue(spoken?.hasSuffix("started by \(helperTitle)") == true, "\(spoken ?? "nil")")
    }
}
