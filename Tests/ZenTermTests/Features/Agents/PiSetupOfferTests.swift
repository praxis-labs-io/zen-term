import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class PiSetupOfferTests: WindowTestCase {
    private static let offerTitle = "Teach Pi to Use zen?"
    private static let updateTitle = "Update zen for Pi?"
    private static let updatedTitle = "Updated zen for Pi"
    private let files = PiSetupFiles(
        skill: Data("skill".utf8), extensionFile: Data("extension".utf8),
        shippedDigests: [
            PiSetupFiles.digest(of: Data("older".utf8)), PiSetupFiles.digest(of: Data("extension".utf8)),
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
        PiCodeSetup.filesOverrideForTesting = files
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
        PiCodeSetup.filesOverrideForTesting = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow(offer: PiSetupOffer) -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: FileManager.default.temporaryDirectory
        )
        controller.piSetupOffer = offer
        controller.mountAndStart()
        controller.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(controller)
        return controller
    }

    private func surface(in controller: WindowController) throws -> RecordingSurface {
        let tab = try XCTUnwrap(controller.tabOrderForTesting.first)
        return try XCTUnwrap(controller.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
    }

    private func start(_ app: String, in controller: WindowController) throws {
        let surface = try surface(in: controller)
        surface.delegate?.surface(surface, programStatusDidChange: TerminalProgramStatus(state: .idle, app: app))
    }

    private func toast(titled title: String, in controller: WindowController) -> ToastView? {
        guard let content = controller.window.contentView else { return nil }
        return descendants(of: content).compactMap { $0 as? ToastView }.first {
            !$0.isDismissing && descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    private func waitForTheSetupCheck() {
        var checked = false
        DispatchQueue.main.async { PiCodeSetup.refresh { _ in checked = true } }
        waitUntil(checked, "a setup check queued after the one Pi starting asked for")
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    func test_piStartingWithoutSetupOffersIt() throws {
        let controller = makeWindow(offer: PiSetupOffer(defaults: defaults))

        try start("pi", in: controller)

        waitUntil(toast(titled: Self.offerTitle, in: controller) != nil, "the Pi setup offer")
    }

    func test_aNotificationTitleNamingPiOffersSetup() throws {
        let controller = makeWindow(offer: PiSetupOffer(defaults: defaults))
        let surface = try surface(in: controller)

        surface.delegate?.surface(
            surface, didPostNotification: TerminalNotification(title: "π - app | pi", body: "Done"))

        waitUntil(toast(titled: Self.offerTitle, in: controller) != nil, "the Pi setup offer")
    }

    func test_aCopilotNotificationDoesNotOfferPiSetup() throws {
        let controller = makeWindow(offer: PiSetupOffer(defaults: defaults))
        let surface = try surface(in: controller)

        surface.delegate?.surface(surface, didPostNotification: TerminalNotification(title: "Copilot", body: "Done"))
        waitForTheSetupCheck()

        XCTAssertNil(toast(titled: Self.offerTitle, in: controller))
    }

    func test_claudeStartingOffersNothingForPi() throws {
        let controller = makeWindow(offer: PiSetupOffer(defaults: defaults))

        try start("claude", in: controller)
        waitForTheSetupCheck()

        XCTAssertNil(toast(titled: Self.offerTitle, in: controller))
    }
}
