import ControlProtocol
import TabKit
import XCTest

@testable import ZenTerm

final class ControlRefusalTests: XCTestCase {
    func test_aCloseRefusalListsWhatItWouldEndAsOneSentence() {
        let panes = [
            ListResult.Pane(token: 31, drawer: nil, title: "npm run dev", cwd: nil, busy: true, agent: nil),
            ListResult.Pane(token: 32, drawer: nil, title: "", cwd: nil, busy: true, agent: nil),
        ]
        let stakes = CloseStakes(closesWindow: true, isRunning: true, panes: panes, floats: ["Scratch"])

        XCTAssertEqual(
            ControlResponder.refusal(closing: "tab w1.t3", stakes).message,
            "Closing tab w1.t3 would close the window and stop npm run dev, pane 32 and Scratch.")
    }

    func test_aWorktreeCommandOnAnotherMachinesWorkspace_isRefused_andOneOnThisMacIsNot() {
        let folder = URL(fileURLWithPath: "/src/app", isDirectory: true)
        var onAir = RunningWorkspace(
            window: 1, id: WorkspaceID(raw: 2), name: "app", folder: folder, isWorktree: false,
            removedWorktreeName: nil)
        let here = onAir
        onAir.machine = "air"

        XCTAssertEqual(WorktreeRefusal.machine(onAir)?.code, .refused)
        XCTAssertEqual(WorktreeRefusal.machine(onAir)?.message, "app is on air. zen makes worktrees on this Mac only.")
        XCTAssertNil(WorktreeRefusal.machine(here))
        XCTAssertNil(WorktreeRefusal.machine(nil))
    }
}
