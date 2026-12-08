import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// The OSC 133 marks a `-c` wrapper emits reach `commandDidFinish`, which gives `zen pane run --wait` its exit code.
@MainActor
@Suite(.serialized)
final class GhosttyProgramExitMarkTests: SurfaceHostSuite {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var results: [TerminalCommandResult] = []

        func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
            results.append(result)
        }
    }

    @Test func theWrappersMarksReportTheProgramsExitCode() async throws {
        let recorder = Recorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        surface.start(
            TerminalSurfaceConfig(
                command: "/bin/sh",
                args: ["-c", "printf '\\033]133;C\\007'; (exit 7); printf '\\033]133;D;%d\\007' $?; sleep 100"]))
        try requireStarted(surface)

        await waitUntil("the command to finish", timeout: .seconds(30)) { !recorder.results.isEmpty }

        #expect(recorder.results.first?.exitCode == 7, "the D mark's status never reached the delegate")
    }
}
