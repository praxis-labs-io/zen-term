import AppKit
import GhosttyKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// Windowless: a pane outside the key window takes only the releases it is owed, and these check that ledger.
@Suite(.leakChecked)
@MainActor
struct GhosttyModifierReleaseTests {
    init() { _ = NSApplication.shared }

    private func host(of surface: GhosttySurface) throws -> GhosttyHostView {
        try #require(surface.view as? GhosttyHostView)
    }

    @Test func theFanOutPairsItsOwnRelease() throws {
        let surface = GhosttySurface()
        defer { surface.terminate() }
        let host = try host(of: surface)
        #expect(host.modifierActionToForward(for: try TypedKey.commandDown.event()) == GHOSTTY_ACTION_PRESS)

        surface.modifiersDidChange(try TypedKey.commandUp.event())

        #expect(
            host.modifierActionToForward(for: try TypedKey.commandUp.event()) == nil,
            "a release the fan-out already sent must not send a second, unpaired one")
    }

    @Test func aPaneThatLeftTheScreenStillTakesTheReleaseItIsOwed() throws {
        let surface = GhosttySurface()
        defer { surface.terminate() }
        let host = try host(of: surface)
        _ = host.modifierActionToForward(for: try TypedKey.commandDown.event())

        surface.modifiersDidChange(try TypedKey.commandUp.event())

        #expect(
            host.modifierActionToForward(for: try TypedKey.commandDown.event()) == GHOSTTY_ACTION_PRESS,
            "a pane off screen settles ⌘, or its stale ⌘ drops the next press as a duplicate")
    }

    @Test func resigningActiveForgetsEveryPanesHeldModifiers() throws {
        let surface = GhosttySurface()
        defer {
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
            surface.terminate()
        }
        let host = try host(of: surface)
        surface.setFocused(false)
        _ = host.modifierActionToForward(for: try TypedKey.commandDown.event())

        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)

        #expect(
            host.modifierActionToForward(for: try TypedKey.commandDown.event()) == GHOSTTY_ACTION_PRESS,
            "the release went to another app, so an unfocused pane forgets ⌘ or drops the next press")
    }
}
