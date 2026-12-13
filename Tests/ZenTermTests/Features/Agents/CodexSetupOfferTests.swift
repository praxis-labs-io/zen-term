import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class CodexSetupOfferTests: WindowTestCase {
    func test_codexTitleOffersSetupAndTheClickInstallsIt() throws {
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
        let environment = try XCTUnwrap(AgentCodeSetup.testEnvironments[.codex])
        let files = BundledAgentFiles([Data("skill".utf8), Data("hook".utf8)])
        AgentCodeSetup.testFiles[.codex] = files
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
        let window = controller.window
        let host = try XCTUnwrap(window.contentView)
        let button = try XCTUnwrap(descendants(of: host).compactMap { $0 as? AppButton }.first { $0.title == "Set Up" })
        let bounds = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
        window.setFrameOrigin(NSPoint(x: bounds.maxX + window.frame.width, y: bounds.maxY + window.frame.height))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        landings.land()
        XCTAssertTrue(try takesAClickAtItsCenter(button))
        click(at: button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil), in: window)

        waitUntil(toastTexts(in: controller).contains("Codex Can Use zen"), "the Codex setup confirmation")
        XCTAssertTrue(toastTexts(in: controller).contains { $0.contains("/hooks") && $0.contains("trust") })
        XCTAssertEqual(try AgentSetup(.codex, files: files, environment: environment).state(), .current)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
