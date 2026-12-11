import Foundation
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct RunningWorkspaceTests {
    private func listed(_ ids: String...) -> [TerminalKit.Machine] {
        ids.map { TerminalKit.Machine(id: $0, name: $0, state: .connected) }
    }

    private let folder = URL(fileURLWithPath: "/tmp/zen-app", isDirectory: true)

    private func workspace(_ raw: Int, on machine: String?, origin: WorktreeOrigin? = nil) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: origin == nil, name: "app \(raw)",
            folder: origin?.path ?? folder, firstTab: TabID(raw), origin: origin, machineID: machine)
    }

    @Test func eachRunningWorkspace_andGhost_namesTheMachineItRunsOn() {
        let parent = Workspace(title: "repo", path: URL(fileURLWithPath: "/tmp/zen-repo"), tabs: [], env: [:])
        let path = URL(fileURLWithPath: "/tmp/zen-repo-wt")
        let origin = WorktreeOrigin(
            parent: parent, worktree: Worktree(path: path, branch: "wt", head: "", isLocked: false))
        let workspaces = [workspace(1, on: nil), workspace(2, on: "air"), workspace(3, on: "air", origin: origin)]

        let listed = RunningWorkspace.listed(
            in: WorkspaceOrder(workspaces, machines: listed("air")), of: workspaces, window: 1)

        #expect(listed.map(\.name) == ["app 1", "app 2", "repo", "app 3"])
        #expect(listed.map(\.machine) == [nil, "air", "air", "air"])
        #expect(listed.map(\.isConfigured) == [true, true, false, false])
    }

    @Test func aFolderAddress_namesOnlyTheWorkspaceOnThisMac() {
        let workspaces = [workspace(1, on: "air"), workspace(2, on: nil)]
        let listed = RunningWorkspace.listed(
            in: WorkspaceOrder(workspaces, machines: listed("air")), of: workspaces, window: 1)

        #expect(listed.filter { $0.sits(at: folder.path) }.map(\.id) == [WorkspaceID(raw: 2)])
    }
}
