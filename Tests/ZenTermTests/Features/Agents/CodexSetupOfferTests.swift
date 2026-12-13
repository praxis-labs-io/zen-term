import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class CodexSetupOfferTests: WindowTestCase {
    func test_codexTitleRoutesToTheSetupOfferAfterInitialDetection() throws {
        let originalFactory = TerminalSurfaceFactory.makeOverride
        let originalPresence = WindowController.isPresent
        let originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        WindowController.isPresent = { _ in true }
        GeneralConfig.setCurrentForTesting(.builtIn)
        defer {
            TerminalSurfaceFactory.makeOverride = originalFactory
            WindowController.isPresent = originalPresence
            GeneralConfig.setCurrentForTesting(originalConfig)
        }
        AgentCodeSetup.testFiles[.codex] = BundledAgentFiles([Data("skill".utf8), Data("hook".utf8)])
        defer { AgentCodeSetup.testFiles[.codex] = nil }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // swiftlint:disable:next window_controller_in_tests - the terminal title crosses the window's surface delegate.
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: FileManager.default.temporaryDirectory
        )
        controller.mountAndStart()
        defer {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }

        let tab = try XCTUnwrap(controller.tabOrderForTesting.first)
        let surface = try XCTUnwrap(controller.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
        let id = try XCTUnwrap(controller.focusedSurfaceIDForTesting)
        controller.identifyAgentForTesting(id, name: "codex")
        controller.agentSetupOffer = AgentSetupOffer(defaults: defaults)
        surface.delegate?.surface(surface, titleDidChange: "codex")

        waitUntil(toastTexts(in: controller).contains("Teach Codex to Use zen?"), "the Codex setup offer")
    }
}
