import Testing

@testable import TerminalKit

@MainActor
struct GhosttyDeferredStartTests {
    @Test func aSurfaceTerminatedBeforeItStarts_neverStarts() {
        let surface = GhosttySurface()

        surface.terminate()
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 100"]))

        let started = surface.isStarted
        #expect(!started, "a held-back start for a pane closed meanwhile would run an orphaned session")
    }
}
