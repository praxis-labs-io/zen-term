import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
final class GhosttyDeferredStartTests: SurfaceHostSuite {
    @Test func aSurfaceTerminatedBeforeItStarts_neverStarts() {
        let surface = hold(GhosttySurface())

        surface.terminate(by: .agent)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 100"]))

        let started = surface.isStarted
        #expect(!started, "a held-back start for a pane closed meanwhile would run an orphaned session")
    }
}
