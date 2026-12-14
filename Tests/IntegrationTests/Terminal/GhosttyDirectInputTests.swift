import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// A surface with its own pty has no write callback, so each GhosttyInput entry point marks it through libghostty's userdata.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyDirectInputTests: SurfaceHostSuite {
    private func started(_ script: String = "echo READY; exec cat") async throws -> GhosttySurface {
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try requireStarted(surface)
        surface.focus()
        surface.setFocused(true)
        await waitUntil("the program to start", timeout: .seconds(10)) {
            surface.text(lastLines: 100)?.contains("READY") == true
        }
        return surface
    }

    @Test func aTypedCharacterIsInput() async throws {
        let surface = try await started()
        let tookInputBefore = surface.hasTakenInput
        #expect(!tookInputBefore, "starting, focus or output counted as input")

        window.sendEvent(try TypedKey.character("a").event(in: window))

        let tookInput = surface.hasTakenInput
        #expect(tookInput)
    }

    @Test func aMouseButtonIsInput() async throws {
        let surface = try await started()
        let press = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        surface.view.mouseDown(with: press)
        let tookInput = surface.hasTakenInput
        #expect(tookInput)
    }
}
