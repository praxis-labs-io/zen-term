import Foundation
import TabKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WorkspaceControllerMachineTests {
    private let folder = URL(fileURLWithPath: "/repo")
    private let worktree = URL(fileURLWithPath: "/repo-worktrees/one")

    private func workspace(on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: nil, folder: folder, firstTab: TabID(1),
            machineID: machine
        )
    }

    private func worktreeWorkspace(on machine: String?) -> WorkspaceController {
        let parent = Workspace(title: "repo", path: folder, tabs: [], env: [:])
        return WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: false, name: nil, folder: worktree, firstTab: TabID(1),
            origin: WorktreeOrigin(
                parent: parent, worktree: Worktree(path: worktree, branch: "one", head: "0000000", isLocked: false)),
            machineID: machine
        )
    }

    @Test func aWorktreeRemovedHereClosesOnlyThisMacsTabsAtThatPath() {
        #expect(workspace(on: nil).isClosedByRemoval(of: folder, tabFolder: folder))
        #expect(!workspace(on: "air").isClosedByRemoval(of: folder, tabFolder: folder))
    }

    @Test func aConfiguredFolderFindsOnlyThisMacsWorkspace() {
        #expect(workspace(on: nil).isConfiguredHere(at: folder))
        #expect(!workspace(on: "air").isConfiguredHere(at: folder))
    }

    @Test func onlyThisMacsWorktreeIsCheckedForRemoval() {
        #expect(worktreeWorkspace(on: nil).worktreeOnThisMac?.path == worktree)
        #expect(worktreeWorkspace(on: "air").worktreeOnThisMac == nil)
        #expect(workspace(on: nil).worktreeOnThisMac == nil)
    }

    @Test func aWorktreeMissingHereMarksOnlyThisMacsWorkspaceAtThatPath() {
        let here = worktreeWorkspace(on: nil)
        let air = worktreeWorkspace(on: "air")

        #expect(here.markWorktreeRemoved(among: [worktree]))
        #expect(!air.markWorktreeRemoved(among: [worktree]))
        #expect(here.isWorktreeRemoved)
        #expect(!air.isWorktreeRemoved)

        #expect(here.markWorktreeRemoved(among: []))
        #expect(!here.isWorktreeRemoved)
    }
}
