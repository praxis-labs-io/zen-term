import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

extension GitProbeCancelTests {
    @Suite(.leakChecked)
    @MainActor
    final class ToolFloatProbeTests {
        private static let availabilityArgv = ["xcode-select", "-p"]

        private let runner = FakeRunner.install()
        private var probes: [GitRepoStatus.RefreshToken] = []
        private lazy var floats = ToolFloatController(
            presentOverlay: { _ in }, sessionCWD: { URL(fileURLWithPath: "/tmp/zen-float-probe-\(UUID().uuidString)") },
            yieldFocus: {}, restoreFocus: {}, makeSurface: { RecordingSurface() }, startShell: { _, _, _, _, _ in },
            probeRepo: { [weak self] cwd, _, completion in
                let probe = GitRepoStatus.probe(cwd, on: .thisMac, completion: completion)
                self?.probes.append(probe)
                return probe
            })

        init() {
            GitCommand.forgetAvailabilityForTesting()
        }

        isolated deinit {
            floats.shutdown(by: .agent)
            MachineCommand.runOverrideForTesting = nil
            GitCommand.forgetAvailabilityForTesting()
        }

        private static func float(_ id: String, requiresGitRepo: Bool) -> ToolFloat {
            ToolFloat(
                id: id, order: 0, title: id, icon: ToolFloatParser.defaultIcon, command: id, dir: nil,
                widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: requiresGitRepo, persist: .ephemeral,
                toggle: Chord(command: true, shift: true, key: "j"))
        }

        @Test func shutdown_stopsTheRepoProbeOfAPendingOpen_fromStartingGit() async {
            let availability = runner.hold(Self.availabilityArgv)
            defer { availability.release() }
            floats.toggle(Self.float("lazygit", requiresGitRepo: true))
            await waitUntil("the probe to wait on the git availability check") { availability.isWaiting }

            floats.shutdown(by: .agent)
            availability.release()
            await waitUntil("the cancelled probe to finish") { self.probes.allSatisfy(\.isSettledForTesting) }

            let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
            #expect(gitRuns.isEmpty, "a probe cancelled at shutdown ran \(gitRuns.map(\.argv))")
        }

        @Test func togglingAFloatWithNoProbe_stopsThePendingOpensProbe_fromStartingGit() async {
            let availability = runner.hold(Self.availabilityArgv)
            defer { availability.release() }
            floats.toggle(Self.float("lazygit", requiresGitRepo: true))
            await waitUntil("the probe to wait on the git availability check") { availability.isWaiting }

            floats.toggle(Self.float("btop", requiresGitRepo: false))
            availability.release()
            await waitUntil("the cancelled probe to finish") { self.probes.allSatisfy(\.isSettledForTesting) }

            let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
            #expect(gitRuns.isEmpty, "a probe of an open another toggle replaced ran \(gitRuns.map(\.argv))")
        }
    }
}
