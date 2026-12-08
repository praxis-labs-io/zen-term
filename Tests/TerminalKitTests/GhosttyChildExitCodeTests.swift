import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// The exit code `surfaceDidExit` reports is the one `zen pane run --wait` gives an agent.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyChildExitCodeTests: SurfaceHostSuite {
    private final class Recorder: NSObject, TerminalSurfaceDelegate {
        var codes: [Int32?] = []

        func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { codes.append(code) }
    }

    @Test func aProgramASignalEnds_neverReportsExitZero() async throws {
        let recorder = Recorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "kill -9 $$"]))
        try requireStarted(surface)

        await waitUntil("the surface to exit", timeout: .seconds(10)) { !recorder.codes.isEmpty }

        #expect(recorder.codes == [nil])
    }
}
