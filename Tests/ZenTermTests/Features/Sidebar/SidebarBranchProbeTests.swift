import Foundation
import TabKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized)
@MainActor
final class SidebarBranchProbeTests {
    private static let availabilityArgv = ["xcode-select", "-p"]

    private let runner = FakeRunner.install()
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock())

    init() {
        GitRepoStatus.resetForTesting()
        GitCommand.forgetAvailabilityForTesting()
    }

    isolated deinit {
        sidebar.shutdown()
        MachineCommand.runOverrideForTesting = nil
        GitCommand.forgetAvailabilityForTesting()
        GitRepoStatus.resetForTesting()
    }

    @Test func shutdown_stopsABranchProbePastItsLastCheck_fromStartingGit() async {
        let availability = runner.hold(Self.availabilityArgv)
        defer { availability.release() }
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: "repo",
            folder: URL(fileURLWithPath: "/tmp/zen-branch-probe-\(UUID().uuidString)"), firstTab: TabID(1))
        sidebar.render(
            order: WorkspaceOrder([workspace], machines: [], newerLayout: []), workspaces: [workspace],
            active: nil, machines: [], newerLayout: [])
        await waitUntil("the probe to wait on the git availability check") { availability.isWaiting }

        sidebar.shutdown()
        availability.release()
        await waitUntil("the cancelled probe to finish") { sidebar.branchProbesSettledForTesting }

        let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
        #expect(gitRuns.isEmpty, "a probe cancelled at shutdown ran \(gitRuns.map(\.argv))")
    }
}
