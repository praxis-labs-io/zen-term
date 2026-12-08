import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class SSHHostRemovalTests: WindowTestCase {
    private let devbox = SSHHostID(alias: "devbox")
    private let typed = SSHHostID(alias: "deploy@10.0.0.5")
    private var configRoot: URL!
    private var originalSurface: (() -> TerminalSurface)?
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var fake: FakeSSHWatchers!

    override func setUpWithError() throws {
        try super.setUpWithError()
        configRoot = try makeTempDir()
        try "ssh-host = devbox\nssh-host = prod\nssh-host = deploy@10.0.0.5\n"
            .write(to: configRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        ConfigLoader.defaultRootOverrideForTesting = configRoot
        AppConfig.reload()
        originalSurface = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        WindowController.isPresent = { _ in true }
        fake = FakeSSHWatchers()
        SSHConnection.watchersOverrideForTesting = fake.watchers
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }
        controllers = []
        SSHConnection.watchersOverrideForTesting = nil
        for host in [devbox, typed] { SSHHostStatusCenter.shared.setConnected(false, host: host) }
        TerminalSurfaceFactory.makeOverride = originalSurface
        WindowController.isPresent = originalPresence
        ConfigReset.toBuiltIn()
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(c)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func open(_ host: SSHHostID, in c: WindowController, connected: Bool = true) {
        c.activate(host)
        fake.answerBeforeLogin = .some(nil)
        c.handle(.newTab)
        fake.ready?()
        if connected { fake.connect(pid: 42) }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func editForm(of host: SSHHostID, in c: WindowController) throws -> AddSSHHostOverlay {
        let content = try XCTUnwrap(c.window.contentView)
        c.activate(host)
        c.handle(.searchSelection)
        return try XCTUnwrap(form(in: content))
    }

    private func form(in view: NSView) -> AddSSHHostOverlay? {
        descendants(of: view).compactMap { $0 as? AddSSHHostOverlay }.first
    }

    private func card(in view: NSView) -> ConfirmCard? {
        descendants(of: view).compactMap { $0 as? ConfirmCard }.first
    }

    private func button(_ title: String, in view: NSView) throws -> AppButton {
        try XCTUnwrap(descendants(of: view).compactMap { $0 as? AppButton }.first { $0.title == title })
    }

    func test_removingAHostThatIsNotOpen_asksFirst() throws {
        let c = makeWindow()
        let content = try XCTUnwrap(c.window.contentView)

        try button("Remove", in: editForm(of: typed, in: c)).onTap()
        let warning = try XCTUnwrap(card(in: content), "an idle host still asks")
        XCTAssertTrue(GeneralConfig.current.sshHostAliases.contains("deploy@10.0.0.5"))
        try button("Remove", in: warning).onTap()
        waitUntil(form(in: content) == nil, "the form to close")

        XCTAssertNil(card(in: content))
        XCTAssertEqual(GeneralConfig.current.sshHostAliases, ["devbox", "prod"])
    }

    func test_aHostOpenInAnotherWindow_warnsHere_andDisconnectsThere() throws {
        let settingsWindow = makeWindow()
        let hostWindow = makeWindow()
        settingsWindow.hostSessionInAnyWindow = { [unowned hostWindow] in hostWindow.session(of: $0) }
        open(devbox, in: hostWindow)
        let content = try XCTUnwrap(settingsWindow.window.contentView)

        try button("Remove", in: editForm(of: devbox, in: settingsWindow)).onTap()
        try button("Remove", in: XCTUnwrap(card(in: content))).onTap()
        drainMainQueue()

        XCTAssertFalse(hostWindow.holdsHost(devbox))
        XCTAssertEqual(fake.ended, [42])
    }

    func test_aConnectedHostRemoved_landsOnTheNextHostConnectedHere_pastAnOnlineOne() throws {
        let prod = SSHHostID(alias: "prod")
        SSHHostStatusCenter.shared.setReachable(true, host: prod)
        defer { SSHHostStatusCenter.shared.setReachable(false, host: prod) }
        let c = makeWindow()
        open(typed, in: c)
        open(devbox, in: c)

        try "ssh-host = prod\nssh-host = deploy@10.0.0.5\n".write(
            to: configRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        drainMainQueue()

        XCTAssertEqual(c.selectedHostForTesting, typed, "devbox sat above prod, which is online but not connected")
        XCTAssertNil(c.connectViewForTesting, "it lands on the connected host's panes")
    }

    func test_aHostRemovedByEditingTheConfig_disconnects() throws {
        let c = makeWindow()
        open(devbox, in: c)

        try "ssh-host = prod\n".write(
            to: configRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        drainMainQueue()

        XCTAssertFalse(c.holdsHost(devbox))
        XCTAssertEqual(fake.ended, [42])
        XCTAssertNotEqual(c.selectedHostForTesting, devbox, "no Connect screen is left for a host that is gone")
    }
}
