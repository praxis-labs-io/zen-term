import ControlProtocol
import LayoutKit
import ServerKit
import WorktreeKit
import XCTest

@testable import zen

final class WorktreeRemovalTests: XCTestCase {
    private let worktree = Worktree(
        path: URL(fileURLWithPath: "/wt/feat-x"), branch: "feat/x", head: "2222222222222222222222222222222222222222",
        isLocked: false)
    private let clean = WorktreeState(files: [], lostCommits: 0)

    private func pane(_ address: String, cwd: String, busy: Bool = false) throws -> ServerTerminal {
        try ServerTerminal.fixture([
            "address": address, "title": busy ? "npm run dev" : "",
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

    private func removal(_ state: WorktreeState?, in layout: ServerLayout) -> WorktreeRemoval {
        WorktreeRemoval(
            worktree: worktree, state: state,
            closing: WorktreeRemoval.closing(WorktreeRemoval.close(worktree, in: layout)))
    }

    func test_itClosesTheWorktreesWorkspace_andATabOpenedInItsFolder_andLeavesTheRest() throws {
        let worktreeTab = tab("t1", cwd: "/wt/feat-x/app")
        let visiting = tab("t2", cwd: "/wt/feat-x/docs")
        let elsewhere = tab("t3", cwd: "/app")
        let onAir = tab("air/t4", cwd: "/wt/feat-x")
        let layout = layout(
            [try pane("t1", cwd: "/wt/feat-x/app"), try pane("t2", cwd: "/wt/feat-x"), try pane("t3", cwd: "/app")],
            here: [
                workspace("/wt/feat-x/app", worktree: true, tabs: [worktreeTab]),
                workspace("/app", tabs: [visiting, elsewhere]),
            ],
            air: [workspace("/wt/feat-x", worktree: true, tabs: [onAir])])

        let close = WorktreeRemoval.close(worktree, in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2"])
        XCTAssertEqual(close.keyed?.key, .tabs([worktreeTab.key, visiting.key]))
        XCTAssertNil(close.keyed?.machine)
        XCTAssertNil(removal(clean, in: layout).refusal)
    }

    func test_aCleanIdleWorktreeThatIsAllTheLayoutHolds_isRefusedForClosingTheWindow() throws {
        let layout = layout(
            [try pane("t1", cwd: "/wt/feat-x")],
            here: [workspace("/wt/feat-x", worktree: true, tabs: [tab("t1", cwd: "/wt/feat-x")])])

        let refusal = removal(clean, in: layout).refusal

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

        let refusal = removal(dirty, in: layout).refusal

        XCTAssertEqual(refusal?.code, .refused)
        XCTAssertEqual(refusal?.message, "Removing feat/x would stop npm run dev and lose 1 uncommitted file.")
        XCTAssertEqual(refusal?.details?.files, ["notes.txt"])
        XCTAssertEqual(refusal?.details?.panes.map(\.title), ["npm run dev"])
    }

    func test_aWorktreeGitCouldNotRead_isRefused() {
        let refusal = removal(nil, in: layout([], here: [])).refusal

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
