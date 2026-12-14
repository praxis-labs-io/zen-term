import ControlProtocol
import LayoutKit
import ServerKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class WorktreeRemovalTests: XCTestCase {
    private let worktree = Worktree(
        path: URL(fileURLWithPath: "/wt/feat-x"), branch: "feat/x", head: "2222222222222222222222222222222222222222",
        isLocked: false)
    private let clean = WorktreeState(files: [], lostCommits: 0)

    private func pane(_ address: String, cwd: String, startedIn started: String? = nil, busy: Bool = false) throws
        -> ServerTerminal
    {
        try ServerTerminal.fixture([
            "address": address, "title": busy ? "npm run dev" : "", "cwd": started ?? cwd,
            "foreground": ["pid": 50, "name": busy ? "npm" : "zsh", "argv": [], "cwd": cwd, "shell": !busy],
        ])
    }

    private func tab(_ address: String, cwd: String) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: cwd, terminal: address)),
            drawers: LayoutDocument.Drawers(), floats: [])
    }

    private func workspace(_ folder: String, worktree: Bool = false, tabs: [LayoutDocument.Tab])
        -> LayoutDocument.Workspace
    {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: !worktree, name: nil, pinnedName: nil,
            worktree: worktree
                ? LayoutDocument.Worktree(parentTitle: "App", parentFolder: "/app", name: "feat-x") : nil,
            tabs: tabs)
    }

    private func layout(
        _ terminals: [ServerTerminal], here: [LayoutDocument.Workspace], air: [LayoutDocument.Workspace] = []
    )
        -> ServerLayout
    {
        ServerLayout(
            terminals: terminals, machines: [ServerMachine(id: "id-air", name: "air", state: "connected")],
            documents: [
                ServerLayout.Held(machine: nil, document: LayoutDocument(workspaces: here)),
                ServerLayout.Held(machine: "air", document: LayoutDocument(workspaces: air)),
            ],
            caller: nil)
    }

    private func removal(_ state: WorktreeState?, in layout: ServerLayout) throws -> WorktreeRemoval {
        WorktreeRemoval(
            worktree: worktree, state: state,
            closing: WorktreeRemoval.closing(try WorktreeRemoval.close(worktree, in: layout)))
    }

    func test_itClosesTheWorktreesWorkspace_andATabThatStartedInItsFolder_andLeavesTheRest() throws {
        let worktreeTab = tab("t1", cwd: "/wt/feat-x/app")
        let movedAway = tab("t2", cwd: "/app/docs")
        let movedIn = tab("t3", cwd: "/wt/feat-x")
        let onAir = tab("air/t4", cwd: "/wt/feat-x")
        let layout = layout(
            [
                try pane("t1", cwd: "/wt/feat-x/app"), try pane("t2", cwd: "/app/docs", startedIn: "/wt/feat-x/docs"),
                try pane("t3", cwd: "/wt/feat-x", startedIn: "/app"),
            ],
            here: [
                workspace("/wt/feat-x/app", worktree: true, tabs: [worktreeTab]),
                workspace("/app", tabs: [movedAway, movedIn]),
            ],
            air: [workspace("/wt/feat-x", worktree: true, tabs: [onAir])])

        let close = try WorktreeRemoval.close(worktree, in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2"])
        XCTAssertEqual(close.keyed?.key, .tabs([worktreeTab.key, movedAway.key]))
        XCTAssertNil(close.keyed?.machine)
        XCTAssertNil(try removal(clean, in: layout).refusal)
    }

    func test_aTerminalTheWorktreesWorkspaceHoldsOutsideATab_endsWithIt() throws {
        let held = workspace("/wt/feat-x/app", worktree: true, tabs: [tab("t1", cwd: "/wt/feat-x/app")])
        let float = try ServerTerminal.fixture([
            "address": "t5", "title": "lazygit", "cwd": "/wt/feat-x/app",
            "labels": [ServerLabel.workspace: held.key.uuidString],
            "foreground": ["pid": 51, "name": "lazygit", "argv": [], "cwd": "/wt/feat-x/app", "shell": false],
        ])
        let layout = layout(
            [try pane("t1", cwd: "/wt/feat-x/app"), float],
            here: [held, workspace("/app", tabs: [tab("t3", cwd: "/app")])])

        let close = try WorktreeRemoval.close(worktree, in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t5"])
        XCTAssertEqual(try removal(clean, in: layout).refusal?.details?.panes.map(\.title), ["lazygit"])
    }

    func test_aWorkspaceEmptiedOnlyOnceAHelpersTabCloses_endsItsOwnTerminalsToo() throws {
        let opened = tab("t2", cwd: "/app")
        let helperTab = tab("t6", cwd: "/app")
        let lastTab = tab("t11", cwd: "/app")
        let app = workspace("/app", tabs: [opened, helperTab, lastTab])
        func terminal(_ address: String, _ labels: [String: String]) throws -> ServerTerminal {
            try ServerTerminal.fixture(["address": address, "title": "", "cwd": "/app", "labels": labels])
        }
        let layout = layout(
            [
                try pane("t2", cwd: "/app", startedIn: "/wt/feat-x"),
                try terminal("t6", [ServerLabel.parent: "t2"]),
                try terminal("t10", [ServerLabel.tab: helperTab.key.uuidString]),
                try terminal("t11", [ServerLabel.parent: "t10"]),
                try terminal("t7", [ServerLabel.workspace: app.key.uuidString]),
            ],
            here: [app, workspace("/other", tabs: [tab("t9", cwd: "/other")])])

        let close = try WorktreeRemoval.close(worktree, in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t2", "t6", "t10", "t11", "t7"])
    }

    func test_aLayoutThisZenCannotRead_isRefused() throws {
        var layout = layout([], here: [])
        layout.unreadable[nil] = ServerLayout.failure(.refused, "A newer ZenTerm wrote this layout.")

        XCTAssertThrowsError(try WorktreeRemoval.close(worktree, in: layout)) { error in
            XCTAssertEqual(error as? ZenFailure, ServerLayout.failure(.refused, "A newer ZenTerm wrote this layout."))
        }
    }

    func test_aCleanIdleWorktreeThatIsAllTheLayoutHolds_isRefusedForClosingTheWindow() throws {
        let layout = layout(
            [try pane("t1", cwd: "/wt/feat-x")],
            here: [workspace("/wt/feat-x", worktree: true, tabs: [tab("t1", cwd: "/wt/feat-x")])])

        let refusal = try removal(clean, in: layout).refusal

        XCTAssertEqual(refusal?.message, "Removing feat/x would close the window.")
        XCTAssertEqual(refusal?.details?.closesWindow, true)
    }

    func test_aRunningTabAndUncommittedFiles_areRefusedInOneList() throws {
        let layout = layout(
            [try pane("t1", cwd: "/wt/feat-x", busy: true), try pane("t3", cwd: "/app")],
            here: [
                workspace("/wt/feat-x", worktree: true, tabs: [tab("t1", cwd: "/wt/feat-x")]),
                workspace("/app", tabs: [tab("t3", cwd: "/app")]),
            ])
        let dirty = WorktreeState(files: [WorktreeFileChange(path: "notes.txt", categories: [])], lostCommits: 0)

        let refusal = try removal(dirty, in: layout).refusal

        XCTAssertEqual(refusal?.code, .refused)
        XCTAssertEqual(refusal?.message, "Removing feat/x would stop npm run dev and lose 1 uncommitted file.")
        XCTAssertEqual(refusal?.details?.files, ["notes.txt"])
        XCTAssertEqual(refusal?.details?.panes.map(\.title), ["npm run dev"])
    }

    func test_aWorktreeGitCouldNotRead_isRefused() throws {
        let refusal = try removal(nil, in: layout([], here: [])).refusal

        XCTAssertEqual(refusal?.message, "Couldn't read feat/x to check for uncommitted files or commits.")
    }

    func test_aRefusalWithSeveralReasonsReadsAsOneList() {
        let state = WorktreeState(files: [WorktreeFileChange(path: "notes.txt", categories: [])], lostCommits: 2)
        let details = ControlError.Details(
            panes: [], floats: ["npm run dev"], closesWindow: true, files: ["notes.txt"], lostCommits: 2)

        let message = WorktreeRemoval.message(removing: worktree, holding: state, isRunning: true, details)

        XCTAssertEqual(
            message,
            "Removing feat/x would close the window, stop npm run dev and lose 2 commits and 1 uncommitted file.")
    }
}
