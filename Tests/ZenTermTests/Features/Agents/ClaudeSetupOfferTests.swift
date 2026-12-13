import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class ClaudeSetupOfferTests: WindowTestCase {
    private static let offerTitle = "Teach Claude Code to Use zen?"
    private static let updateTitle = "Update zen for Claude Code?"
    private static let updatedTitle = "Updated zen for Claude Code"
    private let files = BundledAgentFiles(
        [Data("skill".utf8), Data("hook".utf8)],
        shippedDigests: [
            BundledAgentFiles.digest(of: Data("older".utf8)), BundledAgentFiles.digest(of: Data("hook".utf8)),
        ])
    private let edited = Data("my own skill".utf8)
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var offers: [AgentSetupToasts] = []
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        AgentCodeSetup.testFiles[.claude] = files
        suiteName = "zenterm-claude-offer-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        for c in controllers {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
        }
        controllers = []
        offers = []
        defaults.removePersistentDomain(forName: suiteName)
        AgentCodeSetup.testFiles[.claude] = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow(offer: AgentSetupOffer) -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: FileManager.default.temporaryDirectory
        )
        c.agentSetupOffer = offer
        c.mountAndStart()
        c.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(c)
        return c
    }

    private func surface(in c: WindowController) throws -> RecordingSurface {
        let tab = try XCTUnwrap(c.tabOrderForTesting.first)
        return try XCTUnwrap(c.controllerForTesting(tab: tab)?.allSurfaces.first as? RecordingSurface)
    }

    private func start(_ app: String, in c: WindowController) throws {
        let surface = try surface(in: c)
        surface.delegate?.surface(surface, programStatusDidChange: TerminalProgramStatus(state: .idle, app: app))
    }

    private func startOffer(_ offer: AgentSetupOffer, name: String = "claude") -> NSView {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let presenter = ToastPresenter(host: host, topInset: 0, trailingInset: 0)
        let toasts = AgentSetupToasts(toasts: { presenter }, offer: { offer })
        offers.append(toasts)
        offer.identified(name) { agent, startup in
            toasts.showStartup(startup, for: agent)
        }
        return host
    }

    private func offerToast(in host: NSView?) -> ToastView? {
        toast(titled: Self.offerTitle, in: host)
    }

    private func toast(titled title: String, in host: NSView?) -> ToastView? {
        guard let host else { return nil }
        return descendants(of: host).compactMap { $0 as? ToastView }.first {
            !$0.isDismissing && descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    private func install(skill: Data) throws {
        let setup = AgentSetup(.claude, files: files, environment: ["CLAUDE_CONFIG_DIR": try claudeRoot().path])
        _ = try setup.install()
        try skill.write(to: claudeRoot().appendingPathComponent("skills/zen/SKILL.md"))
    }

    private func installedSkill() throws -> Data {
        try Data(contentsOf: claudeRoot().appendingPathComponent("skills/zen/SKILL.md"))
    }

    private func state() throws -> AgentSetupState {
        try AgentSetup(.claude, files: files, environment: ["CLAUDE_CONFIG_DIR": try claudeRoot().path]).state()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func waitForTheSetupCheck() {
        var checked = false
        DispatchQueue.main.async { AgentCodeSetup.refresh(.claude) { _ in checked = true } }
        waitUntil(checked, "a setup check queued after the one Claude starting asked for")
    }

    private func press(_ title: String, on toast: ToastView) throws {
        let button = try XCTUnwrap(descendants(of: toast).compactMap { $0 as? AppButton }.first { $0.title == title })
        button.performClick(nil)
    }

    private func claudeRoot() throws -> URL {
        try URL(fileURLWithPath: XCTUnwrap(AgentCodeSetup.testEnvironments[.claude]?["CLAUDE_CONFIG_DIR"]))
    }

    func test_claudeStartingWithoutSetupOffersIt() throws {
        let c = makeWindow(offer: AgentSetupOffer(defaults: defaults))

        try start("claude", in: c)

        waitUntil(offerToast(in: c.window.contentView) != nil, "the setup offer")
    }

    func test_claudeTypedAtAShellPromptOffersIt() throws {
        let c = makeWindow(offer: AgentSetupOffer(defaults: defaults))
        let surface = try surface(in: c)

        surface.delegate?.surface(surface, titleDidChange: "\u{2733} Claude Code")

        waitUntil(offerToast(in: c.window.contentView) != nil, "the setup offer")
    }

    func test_anotherAgentStartingOffersNothing() throws {
        let c = startOffer(AgentSetupOffer(defaults: defaults), name: "codex")
        waitForTheSetupCheck()

        XCTAssertNil(offerToast(in: c))
    }

    func test_itOffersOnceALaunchAcrossPresenters() throws {
        let offer = AgentSetupOffer(defaults: defaults)
        let first = startOffer(offer)
        waitUntil(offerToast(in: first) != nil, "the setup offer")
        let toast = try XCTUnwrap(offerToast(in: first))
        toast.onClose?()

        let second = startOffer(offer)
        waitForTheSetupCheck()

        XCTAssertNil(offerToast(in: second))
    }

    func test_notNowAsksAgainOnALaterLaunch() throws {
        let first = startOffer(AgentSetupOffer(defaults: defaults))
        waitUntil(offerToast(in: first) != nil, "the setup offer")
        let close = try XCTUnwrap(
            descendants(of: try XCTUnwrap(offerToast(in: first))).compactMap { $0 as? IconButton }.first {
                $0.accessibilityLabel() == "Dismiss"
            })
        close.onClick()

        let later = startOffer(AgentSetupOffer(defaults: defaults))

        waitUntil(offerToast(in: later) != nil, "the setup offer on a later launch")
        XCTAssertFalse(defaults.bool(forKey: "ClaudeSetupOfferDeclined"))
    }

    func test_dontAskAgainStopsItForGood() throws {
        let first = startOffer(AgentSetupOffer(defaults: defaults))
        waitUntil(offerToast(in: first) != nil, "the setup offer")
        try press("Don't Ask Again", on: try XCTUnwrap(offerToast(in: first)))

        let later = startOffer(AgentSetupOffer(defaults: defaults))
        waitForTheSetupCheck()

        XCTAssertNil(offerToast(in: later))
        XCTAssertTrue(defaults.bool(forKey: "ClaudeSetupOfferDeclined"))
    }

    func test_anInstalledSetupIsNeverOffered() throws {
        _ = try AgentSetup(.claude, files: files, environment: ["CLAUDE_CONFIG_DIR": try claudeRoot().path]).install()
        let c = startOffer(AgentSetupOffer(defaults: defaults))
        waitForTheSetupCheck()

        XCTAssertNil(offerToast(in: c))
    }

    func test_anInstallDeclinedEarlierStillUpdatesWhatIsInstalled() throws {
        defaults.set(true, forKey: "ClaudeSetupOfferDeclined")
        try install(skill: Data("older".utf8))
        let c = startOffer(AgentSetupOffer(defaults: defaults))

        waitUntil(toast(titled: Self.updatedTitle, in: c) != nil, "the update notice")
        XCTAssertEqual(try state(), .current)
    }

    func test_anEditedSetupIsNotOfferedOnceSetupWasDeclined() throws {
        defaults.set(true, forKey: "ClaudeSetupOfferDeclined")
        try install(skill: edited)
        let c = startOffer(AgentSetupOffer(defaults: defaults))
        waitForTheSetupCheck()

        XCTAssertNil(toast(titled: Self.updateTitle, in: c))
        XCTAssertEqual(try installedSkill(), edited)
    }

    func test_aSetupALaterBuildInstalledIsLeftQuietly() throws {
        let later = BundledAgentFiles([Data("later skill".utf8), files.contents[1]], build: 20)
        _ = try AgentSetup(.claude, files: later, environment: ["CLAUDE_CONFIG_DIR": try claudeRoot().path]).install()
        AgentCodeSetup.testFiles[.claude] = BundledAgentFiles(
            [files.contents[0], files.contents[1]], shippedDigests: files.shippedDigests, build: 10)
        let c = startOffer(AgentSetupOffer(defaults: defaults))
        waitForTheSetupCheck()

        XCTAssertNil(toast(titled: Self.updateTitle, in: c))
        XCTAssertNil(toast(titled: Self.updatedTitle, in: c))
        XCTAssertEqual(try installedSkill(), later.contents[0])
    }

    func test_skipThisVersionStopsTheOfferUntilTheFilesChange() throws {
        try install(skill: edited)
        let first = startOffer(AgentSetupOffer(defaults: defaults))
        waitUntil(toast(titled: Self.updateTitle, in: first) != nil, "the update offer")
        try press("Skip This Version", on: try XCTUnwrap(toast(titled: Self.updateTitle, in: first)))
        XCTAssertEqual(defaults.string(forKey: "ClaudeSetupUpdateSkippedVersion"), files.version)

        let later = startOffer(AgentSetupOffer(defaults: defaults))
        waitForTheSetupCheck()
        XCTAssertNil(toast(titled: Self.updateTitle, in: later))
        XCTAssertEqual(try installedSkill(), edited)

        AgentCodeSetup.testFiles[.claude] = BundledAgentFiles(
            [Data("newer skill".utf8), files.contents[1]], shippedDigests: files.shippedDigests)
        let newerBuild = startOffer(AgentSetupOffer(defaults: defaults))
        waitUntil(toast(titled: Self.updateTitle, in: newerBuild) != nil, "the offer for a newer build")
        XCTAssertEqual(try installedSkill(), edited)
    }
}
