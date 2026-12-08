import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// A surface with its own pty has no write callback, so GhosttyInput marks it through libghostty's userdata.
@MainActor
@Suite(.serialized)
final class GhosttyDirectInputTests: SurfaceHostSuite {
    @Test func aTypedCharacterIsInput() async throws {
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "echo READY; exec cat"]))
        try requireStarted(surface)
        surface.focus()
        surface.setFocused(true)
        await waitUntil("the program to start", timeout: .seconds(10)) {
            surface.text(lastLines: 100)?.contains("READY") == true
        }
        let tookInputBefore = surface.hasTakenInput
        #expect(!tookInputBefore, "starting, focus or output counted as input")

        window.sendEvent(try TypedKey.character("a").event(in: window))

        let tookInput = surface.hasTakenInput
        #expect(tookInput)
    }
}
