import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// `zen pane interrupt` signals the pane's foreground group, and the program decides whether it ends.
@MainActor
@Suite(.serialized, .leakChecked)
final class ControlInterruptSignalTests: SurfaceHostSuite {
    private func lines(of surface: TerminalSurface) -> [String] {
        surface.text(lastLines: 10_000)?.components(separatedBy: "\n") ?? []
    }

    @Test func theForegroundGroupOfARealTerminalReceivesSIGINTAndKeepsRunning() async throws {
        let surface = mount(TerminalSurfaceFactory.make())
        let script = "trap 'echo INTERRUPTED' INT; echo READY; while :; do sleep 0.2; echo TICK; done"
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try requireStarted(surface)
        await waitUntil("the loop to start", timeout: .seconds(10)) { self.lines(of: surface).contains("TICK") }
        let foreground = surface.foreground?.pid
        let group = try #require(foreground)
        try #require(group != getpgrp(), "a signal to the test's own group would end the test run")

        var sent: Bool?
        surface.interrupt { sent = $0 }
        #expect(sent == true)

        await waitUntil("a tick after the interrupt", timeout: .seconds(10)) {
            self.lines(of: surface).drop { $0 != "INTERRUPTED" }.contains("TICK")
        }
    }
}
