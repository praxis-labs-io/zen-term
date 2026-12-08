import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// Busy is what makes closing a pane ask first.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyBusyTrackingTests: SurfaceHostSuite {
    private func runSleep(tracksBusy: Bool, frame: NSRect) throws -> GhosttySurface {
        let surface = mount(GhosttySurface(), frame: frame)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 100"], tracksBusy: tracksBusy))
        try requireStarted(surface)
        return surface
    }

    @Test func anUntrackedSessionNeverReadsBusy_whileItsTrackedTwinDoes() async throws {
        let tracked = try runSleep(tracksBusy: true, frame: NSRect(x: 0, y: 0, width: 390, height: 560))
        let untracked = try runSleep(tracksBusy: false, frame: NSRect(x: 400, y: 0, width: 390, height: 560))

        await waitUntil("a program with no prompt marks to read busy, or this proves nothing", timeout: .seconds(5)) {
            tracked.isBusy
        }

        let untrackedIsBusy = untracked.isBusy
        #expect(!untrackedIsBusy, "a session that never emits prompt marks must not read busy")
    }
}
