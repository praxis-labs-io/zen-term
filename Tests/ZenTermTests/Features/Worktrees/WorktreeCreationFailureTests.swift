import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// What a create that fails hands back, on canned git; WorktreeCreationTests runs a create against real git.
@Suite(.leakChecked, .serialized)
final class WorktreeCreationFailureTests {
    private let git = FakeRunner.install()
    private let root: URL
    private let repo: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worktree-creation-failure-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git.repo(at: repo)
    }

    deinit {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
    }

    @Test func aFailureCarriesTheStoresError_andCreatesNothing() async {
        git.reply(["git", "check-ref-format", "refs/heads/feat..x"], exitingWith: 1)
        let target = RepoPickerOverlay.CreateTarget(
            workspace: Workspace(title: "Repo", path: repo, tabs: [], env: [:]), repo: repo)

        let failure: Error? = await withCheckedContinuation { finished in
            WorktreeCreation.start(.newBranch("feat..x", .defaultBranch), from: target) { result in
                switch result {
                case .success: finished.resume(returning: nil)
                case .failure(let error): finished.resume(returning: error)
                }
            }
        }

        #expect(failure as? WorktreeStore.WorktreeError == .invalidBranchName("feat..x"))
        #expect(!git.ran.contains { $0.argv.contains("worktree") || $0.argv.contains("branch") })
    }
}
