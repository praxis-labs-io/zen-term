import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SSHHostChordTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private let originalPresence = WindowController.isPresent
    private var controllers: [WindowController] = []
    private var hosts: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        WindowController.isPresent = { _ in true }
    }

    override func tearDownWithError() throws {
        for host in hosts.map(SSHHostID.init) {
            SSHHostStatusCenter.shared.setConnected(false, host: host)
            SSHHostStatusCenter.shared.setReachable(false, host: host)
        }
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: controller.windowID)
        }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try super.tearDownWithError()
    }

    private func makeWindow(hosts: [String], offline: [String] = [], connected: [String] = []) -> WindowController {
        self.hosts = hosts
        var config = GeneralConfig.builtIn
        config.sshHosts = hosts.map { SSHHostEntry(alias: $0) }
        GeneralConfig.setCurrentForTesting(config)
        for host in hosts where !offline.contains(host) {
            SSHHostStatusCenter.shared.setReachable(true, host: SSHHostID(alias: host))
        }
        for host in connected { SSHHostStatusCenter.shared.setConnected(true, host: SSHHostID(alias: host)) }
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(c)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func selected(_ c: WindowController) -> String? { c.selectedHostForTesting?.alias }

    private func configure(hosts: [String]) {
        var config = GeneralConfig.current
        config.sshHosts = hosts.map { SSHHostEntry(alias: $0) }
        GeneralConfig.setCurrentForTesting(config)
        NotificationCenter.default.post(
            name: .configDidChange, object: nil, userInfo: [ConfigChange.userInfoKey: ConfigChange.sshHosts])
        drainMainQueue()
    }

    func test_removingTheSelectedHost_landsOnTheFirstWorkspace_notAHostThatIsNotConnected() throws {
        let c = makeWindow(hosts: ["a", "b", "c"], connected: ["c"])
        let workspace = c.activeWorkspaceIDForTesting
        c.activate(SSHHostID(alias: "b"))

        configure(hosts: ["a", "c"])

        XCTAssertNil(selected(c), "c reads Connected but holds no workspace in this window")
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
        XCTAssertNil(c.connectViewForTesting)
    }

    func test_removingTheOnlyHost_landsOnTheFirstWorkspace() throws {
        let c = makeWindow(hosts: ["devbox"])
        let workspace = c.activeWorkspaceIDForTesting
        c.activate(SSHHostID(alias: "devbox"))

        configure(hosts: [])

        XCTAssertNil(selected(c))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
        XCTAssertNotNil(c.activeTabIDForTesting)
    }

    func test_removingTheSelectedHost_fromSettings_leavesSettingsOpen() throws {
        let c = makeWindow(hosts: ["a", "b"])
        c.activate(SSHHostID(alias: "a"))
        c.handle(.openSettings)
        XCTAssertTrue(c.isModalOverlayOpen)
        let focused = c.window.firstResponder

        configure(hosts: ["b"])

        XCTAssertNil(selected(c))
        XCTAssertTrue(c.isModalOverlayOpen)
        XCTAssertTrue(c.window.firstResponder === focused, "Settings keeps the keyboard")
    }

    func test_removingAnotherHost_keepsTheSelection() throws {
        let c = makeWindow(hosts: ["a", "b"])
        c.activate(SSHHostID(alias: "a"))

        configure(hosts: ["a"])

        XCTAssertEqual(selected(c), "a")
    }

    private final class ModeHostSpy: KeyModeHosting {
        var modeHandler: ((NSEvent) -> Bool)?
    }

    func test_selectingAHost_endsScrollModeAndTakesItsKeysOffTheHiddenPane() throws {
        let c = makeWindow(hosts: ["devbox"])
        let spy = ModeHostSpy()
        c.keyModeHost = spy
        c.handle(.toggleScrollMode)
        XCTAssertTrue(c.scrollMode.isActive)

        c.activate(SSHHostID(alias: "devbox"))

        XCTAssertFalse(c.scrollMode.isActive)
        XCTAssertNil(spy.modeHandler, "no mode key reaches the hidden terminal")
    }

    func test_selectingAHost_endsSearch() throws {
        let c = makeWindow(hosts: ["devbox"])
        c.handle(.toggleSearch)
        XCTAssertTrue(c.search.isActive)

        c.activate(SSHHostID(alias: "devbox"))

        XCTAssertFalse(c.search.isActive)
    }

}
