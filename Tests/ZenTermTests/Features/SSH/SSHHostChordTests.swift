import AppKit
import TerminalKit
import XCTest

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
        Motion.isReduceMotionEnabled = { true }
        SidebarController.resetLastChoiceForTesting()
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
        SidebarController.resetLastChoiceForTesting()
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

    private func row(_ host: String, in c: WindowController) throws -> NavRow {
        try XCTUnwrap(c.sidebarForTesting.view.hostRowsForTesting.first { $0.titleForTesting == host })
    }

    private func click(_ row: NSView) throws { try sendClick(to: row) }

    private func selected(_ c: WindowController) -> String? { c.selectedHostForTesting?.alias }

    func test_aWorkspaceNumber_reachesAConnectedHost_pastHostsThatAreNotConnected() {
        let c = makeWindow(hosts: ["down", "up", "live"], offline: ["down"], connected: ["live"])

        c.handle(.selectWorkspace(2))

        XCTAssertEqual(selected(c), "live")
    }

    func test_aConnectedHost_takesANumber() {
        let c = makeWindow(hosts: ["live"], connected: ["live"])

        c.handle(.selectWorkspace(2))

        XCTAssertEqual(selected(c), "live")
    }

    func test_aNumberPastTheLastConnectedHost_doesNothing() {
        let c = makeWindow(hosts: ["live", "up", "down"], offline: ["down"], connected: ["live"])
        let workspace = c.activeWorkspaceIDForTesting

        c.handle(.selectWorkspace(3))

        XCTAssertNil(selected(c))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
    }

    func test_nextWorkspace_runsThroughConnectedHostsOnlyAndWrapsBack() {
        let c = makeWindow(hosts: ["up", "down", "live"], offline: ["down"], connected: ["live"])
        let workspace = c.activeWorkspaceIDForTesting

        c.handle(.nextWorkspace)
        XCTAssertEqual(selected(c), "live", "the online and offline hosts are skipped")
        c.handle(.nextWorkspace)
        XCTAssertNil(selected(c))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
    }

    func test_previousWorkspace_fromTheWorkspace_landsOnTheLastConnectedHost() {
        let c = makeWindow(hosts: ["live", "up", "down"], offline: ["down"], connected: ["live"])

        c.handle(.prevWorkspace)

        XCTAssertEqual(selected(c), "live")
    }

    func test_fromAHostThatIsNotConnected_theCycleStepsToTheNearestConnectedRow() throws {
        let c = makeWindow(
            hosts: ["before", "down", "up", "after"], offline: ["down"], connected: ["before", "after"])
        let workspace = c.activeWorkspaceIDForTesting

        for host in ["down", "up"] {
            try click(row(host, in: c))
            XCTAssertEqual(selected(c), host, "clicking a host that is not connected still opens it")
            c.handle(.nextWorkspace)
            XCTAssertEqual(selected(c), "after")

            try click(row(host, in: c))
            c.handle(.prevWorkspace)
            XCTAssertEqual(selected(c), "before")
        }

        c.handle(.prevWorkspace)
        XCTAssertNil(selected(c))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
    }

    private func status(_ host: String, in c: WindowController) throws -> String? {
        try row(host, in: c).accessibilityValue() as? String
    }

    func test_hostRows_sayTheirStatusToVoiceOver_showNoStatusWord_andMuteAnOfflineChip() throws {
        let c = makeWindow(hosts: ["down", "up", "live"], offline: ["down"], connected: ["live"])

        for host in ["down", "up", "live"] { XCTAssertEqual(try row(host, in: c).detailForTesting, "", host) }
        XCTAssertEqual(try row("down", in: c).processBadgeForTesting?.process, ProcessIcon.offlineHost.faded)
        XCTAssertEqual(try row("up", in: c).processBadgeForTesting?.process, .unconnectedHost)
        XCTAssertEqual(try row("live", in: c).processBadgeForTesting?.process, .host)
        XCTAssertEqual(try status("down", in: c), "Offline")
        XCTAssertEqual(try status("up", in: c), "Online")
        XCTAssertEqual(try status("live", in: c), "Connected")
    }

    func test_anOfflineHost_paintsItsTitleFaint_andOnceReachable_subtleWhileNotCurrent_inPlace() throws {
        let c = makeWindow(hosts: ["devbox"], offline: ["devbox"])
        let row = try row("devbox", in: c)
        XCTAssertEqual(row.titleInkForTesting, Theme.current.chrome.ink(.faint))

        SSHHostStatusCenter.shared.setReachable(true, host: SSHHostID(alias: "devbox"))

        XCTAssertTrue(try self.row("devbox", in: c) === row, "the row is repainted, not rebuilt")
        XCTAssertEqual(try status("devbox", in: c), "Online")
        XCTAssertEqual(row.processBadgeForTesting?.process, .unconnectedHost, "online but not connected stays muted")
        XCTAssertEqual(row.titleInkForTesting, Theme.current.chrome.ink(.subtle))

        SSHHostStatusCenter.shared.setConnected(true, host: SSHHostID(alias: "devbox"))

        XCTAssertEqual(try status("devbox", in: c), "Connected")
        XCTAssertEqual(
            row.titleInkForTesting, Theme.current.chrome.ink(.subtle), "connected but not the one you are on")
        XCTAssertEqual(row.processBadgeForTesting?.process, .host, "connecting lifts the chip into the accent")
    }

    func test_aHostConnecting_repaintsItsStatusInPlace() throws {
        let c = makeWindow(hosts: ["devbox"])
        let online = try row("devbox", in: c)

        SSHHostStatusCenter.shared.setConnected(true, host: SSHHostID(alias: "devbox"))

        XCTAssertTrue(try row("devbox", in: c) === online, "the row is repainted, not rebuilt")
        XCTAssertEqual(try status("devbox", in: c), "Connected")
    }

    func test_onlyConnectedHostRows_offerAWorkspaceShortcut() throws {
        let c = makeWindow(hosts: ["down", "up", "live"], offline: ["down"], connected: ["live"])

        XCTAssertEqual(try row("live", in: c).tooltip?.label, "Open host")
        XCTAssertEqual(
            try row("live", in: c).tooltip?.shortcutForTesting, CommandCatalog.spec(for: .selectWorkspace(2)).shortcut)
        XCTAssertNil(try row("up", in: c).tooltip?.shortcutForTesting)
        XCTAssertNil(try row("down", in: c).tooltip?.shortcutForTesting)
    }

    func test_aHostDisconnecting_takesItsNumberAndRedrawsItsRow() throws {
        let c = makeWindow(hosts: ["devbox"], connected: ["devbox"])

        SSHHostStatusCenter.shared.setConnected(false, host: SSHHostID(alias: "devbox"))

        XCTAssertEqual(try status("devbox", in: c), "Online")
        XCTAssertNil(try row("devbox", in: c).tooltip?.shortcutForTesting)
        c.handle(.selectWorkspace(2))
        XCTAssertNil(selected(c))
    }

    func test_aStatusChange_keepsKeyboardFocusOnTheHostsRow() throws {
        let c = makeWindow(hosts: ["devbox", "other"])
        XCTAssertTrue(c.sidebarForTesting.focusStop(.host("devbox")))

        SSHHostStatusCenter.shared.setReachable(false, host: SSHHostID(alias: "devbox"))

        XCTAssertEqual(c.sidebarForTesting.focusedStop, .host("devbox"))
        XCTAssertTrue(c.window.firstResponder === (try row("devbox", in: c)))
    }

    private func configure(hosts: [String]) {
        var config = GeneralConfig.current
        config.sshHosts = hosts.map { SSHHostEntry(alias: $0) }
        GeneralConfig.setCurrentForTesting(config)
        NotificationCenter.default.post(
            name: .configDidChange, object: nil, userInfo: [ConfigChange.userInfoKey: ConfigChange.sshHosts])
        let drained = expectation(description: "main queue")
        OperationQueue.main.addOperation { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    func test_removingTheSelectedHost_landsOnTheFirstWorkspace_notAHostThatIsNotConnected() throws {
        let c = makeWindow(hosts: ["a", "b", "c"], connected: ["c"])
        let workspace = c.activeWorkspaceIDForTesting
        try click(row("b", in: c))

        configure(hosts: ["a", "c"])

        XCTAssertNil(selected(c), "c reads Connected but holds no workspace in this window")
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
        XCTAssertNil(c.connectViewForTesting)
    }

    func test_removingTheOnlyHost_landsOnTheFirstWorkspace() throws {
        let c = makeWindow(hosts: ["devbox"])
        let workspace = c.activeWorkspaceIDForTesting
        try click(row("devbox", in: c))

        configure(hosts: [])

        XCTAssertNil(selected(c))
        XCTAssertEqual(c.activeWorkspaceIDForTesting, workspace)
        XCTAssertNotNil(c.activeTabIDForTesting)
    }

    func test_removingTheSelectedHost_fromSettings_leavesSettingsOpen() throws {
        let c = makeWindow(hosts: ["a", "b"])
        try click(row("a", in: c))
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
        try click(row("a", in: c))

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

        try click(row("devbox", in: c))

        XCTAssertFalse(c.scrollMode.isActive)
        XCTAssertNil(spy.modeHandler, "no mode key reaches the hidden terminal")
    }

    func test_selectingAHost_endsSearch() throws {
        let c = makeWindow(hosts: ["devbox"])
        c.handle(.toggleSearch)
        XCTAssertTrue(c.search.isActive)

        try click(row("devbox", in: c))

        XCTAssertFalse(c.search.isActive)
    }

    func test_aNewHost_readsOfflineAndTakesNoNumber_untilItConnects() throws {
        let c = makeWindow(hosts: [])
        configure(hosts: ["fresh"])
        hosts = ["fresh"]

        XCTAssertEqual(try status("fresh", in: c), "Offline")
        c.handle(.selectWorkspace(2))
        XCTAssertNil(selected(c), "an unanswered host is not a stop")

        SSHHostStatusCenter.shared.setReachable(true, host: SSHHostID(alias: "fresh"))
        c.handle(.selectWorkspace(2))
        XCTAssertNil(selected(c), "an online host is not a stop either")

        SSHHostStatusCenter.shared.setConnected(true, host: SSHHostID(alias: "fresh"))
        c.handle(.selectWorkspace(2))
        XCTAssertEqual(selected(c), "fresh")
    }

    func test_theConnectScreen_dropsTheTabBarBand_whileTheSidebarIsDocked_andKeepsItCollapsed() throws {
        let reduceMotion = Motion.isReduceMotionEnabled
        Motion.isReduceMotionEnabled = { true }
        defer { Motion.isReduceMotionEnabled = reduceMotion }
        let c = makeWindow(hosts: ["devbox"])
        XCTAssertTrue(c.sidebarForTesting.isDocked)
        XCTAssertEqual(c.tabBarFrameForTesting.height, TabBarView.height, "a workspace shows its tabs")

        try click(row("devbox", in: c))
        c.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNotNil(c.connectViewForTesting)
        XCTAssertEqual(c.tabBarFrameForTesting.height, 0, "Connect has no tabs, so its card takes the band")

        c.handle(.toggleSidebar)
        c.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(c.sidebarForTesting.isDocked)
        XCTAssertEqual(
            c.tabBarFrameForTesting.height, TabBarView.height, "the band holds the collapsed sidebar's toggle")

        c.handle(.toggleSidebar)
        c.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(c.tabBarFrameForTesting.height, 0)
    }
}
