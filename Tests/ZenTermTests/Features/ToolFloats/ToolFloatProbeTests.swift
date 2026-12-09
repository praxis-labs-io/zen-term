import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class ToolFloatProbeTests {
    private static let availabilityArgv = ["xcode-select", "-p"]

    private let runner = FakeRunner.install()
    private var probes: [GitRepoStatus.RefreshToken] = []
    private lazy var floats = ToolFloatController(
        presentOverlay: { _ in }, sessionCWD: { URL(fileURLWithPath: "/tmp/zen-float-probe-\(UUID().uuidString)") },
        yieldFocus: {}, restoreFocus: {}, makeSurface: { RecordingSurface() }, startShell: { _, _, _, _ in },
        probeRepo: { [weak self] cwd, _, completion in
            let probe = GitRepoStatus.probe(cwd, on: .thisMac, completion: completion)
            self?.probes.append(probe)
            return probe
        })

    init() {
        GitCommand.forgetAvailabilityForTesting()
    }

    isolated deinit {
        floats.shutdown()
        MachineCommand.runOverrideForTesting = nil
        GitCommand.forgetAvailabilityForTesting()
    }

    @Test func shutdown_stopsTheRepoProbeOfAPendingOpen_fromStartingGit() async {
        let availability = runner.hold(Self.availabilityArgv)
        defer { availability.release() }
        floats.toggle(
            ToolFloat(
                id: "lazygit", order: 0, title: "lazygit", icon: ToolFloatParser.defaultIcon, command: "lazygit",
                dir: nil, widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: true, persist: .ephemeral,
                toggle: Chord(command: true, shift: true, key: "j")))
        await waitUntil("the probe to wait on the git availability check") { availability.isWaiting }

        floats.shutdown()
        availability.release()
        await waitUntil("the cancelled probe to finish") { self.probes.allSatisfy(\.isSettledForTesting) }

        let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
        #expect(gitRuns.isEmpty, "a probe cancelled at shutdown ran \(gitRuns.map(\.argv))")
    }
}
