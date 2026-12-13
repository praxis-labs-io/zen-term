import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class PiSetupOfferTests: WindowTestCase {
    private static let offerTitle = "Teach Pi to Use zen?"
    private let files = BundledAgentFiles(
        [Data("skill".utf8), Data("extension".utf8)],
        shippedDigests: [
            BundledAgentFiles.digest(of: Data("older".utf8)), BundledAgentFiles.digest(of: Data("extension".utf8)),
        ])
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        AgentCodeSetup.testFiles[.pi] = files
        suiteName = "zenterm-pi-offer-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }
        controllers = []
        defaults.removePersistentDomain(forName: suiteName)
        AgentCodeSetup.testFiles[.pi] = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow(offer: AgentSetupOffer) -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: FileManager.default.temporaryDirectory
        )
        controller.agentSetupOffer = offer
        controller.mountAndStart()
        controller.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(controller)
        return controller
    }

    private func surface(in controller: WindowController) throws -> RecordingSurface {
        let tab = try XCTUnwrap(controller.tabOrderForTesting.first)
        return try XCTUnwrap(controller.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
    }

    private func toast(titled title: String, in controller: WindowController) -> ToastView? {
        guard let content = controller.window.contentView else { return nil }
        return descendants(of: content).compactMap { $0 as? ToastView }.first {
            !$0.isDismissing && descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    private func waitForTheSetupCheck() {
        var checked = false
        DispatchQueue.main.async { AgentCodeSetup.refresh(.pi) { _ in checked = true } }
        waitUntil(checked, "a setup check queued after the one Pi starting asked for")
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    func test_preferencesKeepTheirExistingKeys() {
        let offer = AgentSetupOffer(defaults: defaults)
        offer.decline(.pi)
        offer.skipUpdate(for: .pi, to: files.version)
        XCTAssertTrue(defaults.bool(forKey: "PiSetupOfferDeclined"))
        XCTAssertEqual(defaults.string(forKey: "PiSetupUpdateSkippedVersion"), files.version)
    }

    func test_identifyingPiOffersSetup() {
        let offer = AgentSetupOffer(defaults: defaults)
        var offered: ManagedAgent?
        offer.identified("pi · gpt-5-codex") { agent, _ in offered = agent }
        waitForTheSetupCheck()
        XCTAssertEqual(offered, .pi)
    }

    func test_aNotificationTitleNamingPiOffersSetup() throws {
        let controller = makeWindow(offer: AgentSetupOffer(defaults: defaults))
        let surface = try surface(in: controller)

        surface.delegate?.surface(
            surface, didPostNotification: TerminalNotification(title: "π - app | pi", body: "Done"))

        waitUntil(toast(titled: Self.offerTitle, in: controller) != nil, "the Pi setup offer")
    }

    func test_identifyingCopilotDoesNotOfferPiSetup() {
        let offer = AgentSetupOffer(defaults: defaults)
        var offered: ManagedAgent?
        offer.identified("Copilot") { agent, _ in offered = agent }
        waitForTheSetupCheck()
        XCTAssertNotEqual(offered, .pi)
    }

    func test_claudeStartingOffersNothingForPi() {
        let offer = AgentSetupOffer(defaults: defaults)
        var offered: ManagedAgent?
        offer.identified("claude") { agent, _ in offered = agent }
        waitForTheSetupCheck()
        XCTAssertNotEqual(offered, .pi)
    }
}
