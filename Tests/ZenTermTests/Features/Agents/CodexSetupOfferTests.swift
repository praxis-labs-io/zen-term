import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class CodexSetupOfferTests: WindowTestCase {
    func test_codexTitleOffersSetupAndTheButtonInstallsIt() throws {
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

        // swiftlint:disable:next window_controller_in_tests - the Codex terminal title and toast button cross the window.
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: FileManager.default.temporaryDirectory
        )
        controller.agentSetupOffer = AgentSetupOffer(defaults: defaults)
        controller.mountAndStart()
        defer {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }

        let tab = try XCTUnwrap(controller.tabOrderForTesting.first)
        let surface = try XCTUnwrap(controller.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
        surface.delegate?.surface(surface, titleDidChange: "codex")

        let title = "Teach Codex to Use zen?"
        waitUntil(toastTexts(in: controller).contains(title), "the Codex setup offer")
        let host = try XCTUnwrap(controller.window.contentView)
        let toast = try XCTUnwrap(
            descendants(of: host).compactMap { $0 as? ToastView }.first {
                descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
            })
        let button = try XCTUnwrap(
            descendants(of: toast).compactMap { $0 as? AppButton }.first { $0.title == "Set Up" })
        landings.land()
        XCTAssertTrue(try takesAClickAtItsCenter(button))
        button.performClick(nil)

        waitUntil(toastTexts(in: controller).contains("Codex Can Use zen"), "the Codex setup confirmation")
        XCTAssertTrue(toastTexts(in: controller).contains { $0.contains("/hooks") && $0.contains("trust") })
        XCTAssertEqual(try AgentSetup(.codex, files: files, environment: environment).state(), .current)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }
}
