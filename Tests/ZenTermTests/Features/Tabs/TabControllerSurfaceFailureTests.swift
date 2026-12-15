import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class TabControllerSurfaceFailureTests {
    private var controller: TabController?

    isolated deinit {
        controller?.shutdown(by: .agent)
    }

    @Test func commandCompletionRelaysFromDrawerToWindowOwner() throws {
        var spawned: [RecordingSurface] = []
        let controller = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            })
        self.controller = controller
        controller.start()
        controller.toggleDrawer(.bottom)
        let drawer = try #require(spawned.last)
        var received: TerminalCommandResult?
        controller.onCommandFinished = { received = $1 }
        let result = TerminalCommandResult(exitCode: 2, duration: 18)

        drawer.delegate?.surface(drawer, commandDidFinish: result)

        #expect(received == result)
    }

    @Test func bottomDrawerSurfaceFailsToStart_warnsAndTearsDown() async throws {
        var armFailure = false
        var armedDrawer: RecordingSurface?
        let controller = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                if armFailure {
                    surface.failOnStart = true
                    armedDrawer = surface
                }
                return surface
            })
        self.controller = controller
        var toasts: [ToastContent] = []
        controller.onRequestToast = { toasts.append($0) }
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.view.layoutSubtreeIfNeeded()

        armFailure = true
        controller.toggleDrawer(.bottom)
        armFailure = false
        let drawer = try #require(armedDrawer, "opening the drawer must spawn its surface")

        await waitUntil("the dead drawer is torn down") { drawer.terminated }

        #expect(
            toasts.contains { $0.variant == .warning },
            "a dead drawer surfaces a warning toast (identity dispatch matched)")
    }
}
