import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

extension GitProbeCancelTests {
    @Suite(.leakChecked)
    @MainActor
    final class PendingModalTests {
        private static let availabilityArgv = ["xcode-select", "-p"]

        private let runner = FakeRunner.install()

        init() {
            GitCommand.forgetAvailabilityForTesting()
        }

        isolated deinit {
            MachineCommand.runOverrideForTesting = nil
            GitCommand.forgetAvailabilityForTesting()
        }

        @Test func endingAWorktreeFormLoad_stopsItsOptionsRead_fromStartingGit() async {
            let availability = runner.hold(Self.availabilityArgv)
            defer { availability.release() }
            var pending = PendingModal()
            pending.kind = .worktreeForm
            let read = GitRepoStatus.createOptions(
                in: URL(fileURLWithPath: "/tmp/zen-worktree-options-\(UUID().uuidString)"), on: .thisMac
            ) { _ in }
            pending.read = read
            await waitUntil("the read to wait on the git availability check") { availability.isWaiting }

            pending.kind = nil
            availability.release()
            await waitUntil("the cancelled read to finish") { read.isSettledForTesting }

            let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
            #expect(gitRuns.isEmpty, "a read whose card load ended ran \(gitRuns.map(\.argv))")
        }
    }
}
