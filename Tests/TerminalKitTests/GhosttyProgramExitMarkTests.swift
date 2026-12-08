import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// The OSC 133 marks a `-c` wrapper emits reach `commandDidFinish`, which gives `zen pane run --wait` its exit code.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyProgramExitMarkTests: SurfaceHostSuite {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var results: [TerminalCommandResult] = []

        func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
            results.append(result)
        }
    }

    private func results(of script: String) async throws -> [TerminalCommandResult] {
        let recorder = Recorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try requireStarted(surface)
        await waitUntil("the command to finish", timeout: .seconds(30)) { !recorder.results.isEmpty }
        return recorder.results
    }

    @Test func theWrappersMarksReportTheProgramsExitCode() async throws {
        let results = try await results(
            of: "printf '\\033]133;C\\007'; (exit 7); printf '\\033]133;D;%d\\007' $?; sleep 100")

        #expect(results.first?.exitCode == 7, "the D mark's status never reached the delegate")
    }

    @Test func aFinishMarkWithoutAStartMark_reportsNothing() async throws {
        let results = try await results(
            of: "printf '\\033]133;D;%d\\007' 3; printf '\\033]133;C\\007'; (exit 5); "
                + "printf '\\033]133;D;%d\\007' $?; sleep 100")

        #expect(results.map(\.exitCode) == [5], "libghostty drops a stop with no start, so the C mark is required")
    }
}
