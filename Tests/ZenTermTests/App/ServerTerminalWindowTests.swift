import AppKit
import ServerKit
import ServerTestSupport
import XCTest
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

// Panes on their own zen-server session, with its own state and config, never the user's server.
final class ServerTerminalWindowTests: WindowTestCase {
    // A hang guard for a wait on the test's own server, which a loaded CI machine answers slowly.
    private static let serverTimeout: Duration = .seconds(20)

    private var root: TestServerRoot!
    private var endpoint: ServerEndpoint!
    private var server: TerminalServer!
    private var probe: ServerConnection!
    private var originalConfig: GeneralConfig!
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var delegates: [AppDelegate] = []
    private var viewsSuite = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path) else {
            throw XCTSkip("build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        }
        root = try TestServerRoot()
        endpoint = root.endpoint
        server = root.terminalServer()
        probe = ServerConnection(endpoint: endpoint)
        try FileManager.default.createDirectory(at: zshConfig, withIntermediateDirectories: true)
        originalConfig = GeneralConfig.current
        var general = GeneralConfig.builtIn
        general.shell = try zshReadingTestConfig().path
        GeneralConfig.setCurrentForTesting(general)
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { GhosttySurface() }
    }

    override func tearDownWithError() throws {
        for c in controllers + delegates.flatMap(\.windowsForTesting) {
            for wait in c.paneWaits.pending { wait.cancel() }
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        delegates = []
        if !viewsSuite.isEmpty { UserDefaults().removePersistentDomain(forName: viewsSuite) }
        TerminalSurfaceFactory.makeOverride = originalOverride
        if let originalConfig { GeneralConfig.setCurrentForTesting(originalConfig) }
        AgentNotifier.shared.onActivate = nil
        probe?.close()
        root?.end()
        try super.tearDownWithError()
    }

    private var zshConfig: URL { root.url.appendingPathComponent("z") }

    // Named zsh so shell integration still applies. Ghostty's zsh integration takes ZDOTDIR and hands back
    // GHOSTTY_ZSH_ZDOTDIR, so the config folder goes in whichever one the integration left.
    private func zshReadingTestConfig() throws -> URL {
        let bin = root.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let zsh = bin.appendingPathComponent("zsh")
        let script = """
            #!/bin/sh
            if [ -n "$ZDOTDIR" ]; then export GHOSTTY_ZSH_ZDOTDIR='\(zshConfig.path)'
            else export ZDOTDIR='\(zshConfig.path)'; fi
            exec /bin/zsh "$@"

            """
        try Data(script.utf8).write(to: zsh)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zsh.path)
        return zsh
    }

    private func window() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory, terminalServer: server)
        controllers.append(c)
        c.mountAndStart()
        c.window.orderFront(nil)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func launch(_ server: TerminalServer, ownsServerTerminals: Bool = true) throws -> AppDelegate {
        if viewsSuite.isEmpty { viewsSuite = "zenterm-server-views-\(UUID().uuidString)" }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: viewsSuite))
        let delegate = AppDelegate(
            windowFrames: WindowFrameMemory(defaults: defaults), layoutViews: LayoutViewMemory(defaults: defaults))
        delegates.append(delegate)
        delegate.layoutLoadClock = ManualClock()
        delegate.terminalServer = server
        delegate.openLaunchWindowsForTesting(ownsServerTerminals: ownsServerTerminals)
        return delegate
    }

    private func quit(_ delegate: AppDelegate) async {
        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
    }

    private func storedLayout() async throws -> LayoutDocument? {
        try await probe.connect()
        return try await probe.document(named: LayoutDocument.name).json.map(LayoutDocument.decode)
    }

    // Quit before this writes panes without addresses, and the relaunch adopts their terminals as leftovers.
    private func awaitAddresses(_ c: WindowController) async {
        await waitUntil("the app to know every pane's address", timeout: Self.serverTimeout) {
            c.layout(address: { self.server.address(of: $0) }).allSatisfy { workspace in
                workspace.tabs.allSatisfy { $0.terminals.allSatisfy { $0.terminal != nil } }
            }
        }
    }

    private func workspaceKeys(_ c: WindowController) -> Set<String> {
        Set(c.layout(address: { _ in nil }).map(\.key.uuidString))
    }

    private func liveTerminals(in keys: Set<String>) async throws -> [ServerTerminal] {
        try await probe.connect()
        return try await probe.terminals().filter { $0.isLive && keys.contains($0.labels[ServerLabel.workspace] ?? "") }
    }

    private func liveTerminals(of c: WindowController) async throws -> [ServerTerminal] {
        try await liveTerminals(in: workspaceKeys(c))
    }

    func test_aShellRunsInAServerTerminal_andQuitWouldNotAsk() async throws {
        let c = window()
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).count == 1
        }

        let live = try await liveTerminals(of: c)
        let terminal = try XCTUnwrap(live.first)
        XCTAssertEqual(terminal.argv.first, GeneralConfig.current.shell)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        XCTAssertEqual(terminal.labels[ServerLabel.workspace], workspaceKeys(c).first)
        XCTAssertEqual(terminal.labels[ServerLabel.tab], tab.key.uuidString)
        XCTAssertEqual(terminal.labels[ServerLabel.pane], tab.paneHandles.first.map { String($0.token) })
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await waitUntil("the shell's output on screen", timeout: Self.serverTimeout) {
            !(surface.activeScreenText ?? "").allSatisfy(\.isWhitespace)
        }
        XCTAssertFalse(c.quitWouldStopWork(outside: server), "quit would ask about a pane it keeps running")
    }

    func test_quitLeavesTheTerminalRunning_andTheSessionSweepNeverReachesIt() async throws {
        let delegate = AppDelegate()
        delegate.terminalServer = server
        delegate.addWindowForTesting()
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        await waitUntil("the pane's spawned terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).first?.pid != nil
        }
        let started = try await liveTerminals(of: c)
        let pid = try XCTUnwrap(started.first?.pid)
        let keys = workspaceKeys(c)

        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
        let swept = expectation(description: "the session sweeps finished")
        ShellSessionReaper.shared.reapOrphans()
        ShellSessionReaper.shared.drain(timeout: 10) { swept.fulfill() }
        await fulfillment(of: [swept], timeout: 10)

        let kept = try await liveTerminals(in: keys)
        XCTAssertEqual(kept.map(\.pid), [pid], "quit ended the terminal")
        XCTAssertEqual(kill(pid_t(pid), 0), 0, "the terminal's shell is gone")
    }

    func test_quitWritesTheLayoutDocumentBeforeTheWindowsTearDown() async throws {
        let delegate = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        c.newTabForTesting()
        await waitUntil("both tabs' terminals", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).count == 2
        }
        await waitUntil("the app to know both terminals' addresses", timeout: Self.serverTimeout) {
            c.layout(address: { self.server.address(of: $0) }).first?.tabs.allSatisfy {
                guard case .leaf(let pane) = $0.panes else { return false }
                return pane.terminal != nil
            } == true
        }

        let keys = workspaceKeys(c)
        await quit(delegate)

        let layoutStored = try await storedLayout()

        let layout = try XCTUnwrap(layoutStored)
        XCTAssertEqual(layout.workspaces.count, 1)
        let workspace = try XCTUnwrap(layout.workspaces.first, "quit wrote the layout after the teardown")
        let addresses = workspace.tabs.compactMap {
            guard case .leaf(let pane) = $0.panes else { return nil as String? }
            return pane.terminal
        }
        let live = try await liveTerminals(in: keys).map(\.address)
        XCTAssertEqual(Set(addresses), Set(live), "the document does not name the tabs' terminals")
    }

    func test_aRelaunchRestoresTheLayoutQuitSaved_andItsFirstWriteKeepsIt() async throws {
        let first = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        c.handle(.splitVertical)
        c.newTabForTesting()
        await waitUntil("three terminals", timeout: Self.serverTimeout) { try await liveTerminals(of: c).count == 3 }
        await awaitAddresses(c)
        await quit(first)
        let savedStored = try await storedLayout()
        let saved = try XCTUnwrap(savedStored)

        let relaunched = root.terminalServer()
        let second = try launch(relaunched)
        await waitUntil("the restored window", timeout: Self.serverTimeout) { !second.windowsForTesting.isEmpty }
        let restored = try XCTUnwrap(second.windowsForTesting.first)

        XCTAssertEqual(second.windowsForTesting.count, 1)
        let workspace = try XCTUnwrap(restored.layout(address: { _ in nil }).first)
        XCTAssertEqual(workspace.key, saved.workspaces.first?.key)
        XCTAssertEqual(workspace.tabs.count, 2)
        guard case .split = workspace.tabs[0].panes else { return XCTFail("the split did not come back") }
        let view = try XCTUnwrap(restored.layoutView(address: { relaunched.address(of: $0) }).workspaces.first)
        XCTAssertEqual(view.activeTab, saved.workspaces.first?.tabs[1].key, "the active tab did not come back")
        guard case .split(_, _, _, .leaf(let focused))? = saved.workspaces.first?.tabs[0].panes else {
            return XCTFail("the saved split has no second pane")
        }
        XCTAssertEqual(view.tabs.first?.focusedPane, focused.terminal, "the split's focused pane did not come back")
        await waitUntil("the restored panes' terminals", timeout: Self.serverTimeout) {
            try await liveTerminals(of: restored).count == 3
        }
        await waitUntil("the relaunch's own write", timeout: Self.serverTimeout) {
            let stored = try await storedLayout()
            let addresses = stored?.workspaces.first?.tabs.compactMap { tab -> String? in
                guard case .leaf(let pane) = tab.panes else { return nil }
                return pane.terminal
            }
            let live = try await liveTerminals(of: restored).map(\.address)
            return addresses?.allSatisfy(live.contains) == true && addresses?.isEmpty == false
        }
        let rewrittenStored = try await storedLayout()
        let rewritten = try XCTUnwrap(rewrittenStored)
        XCTAssertEqual(
            rewritten.workspaces.map(\.key), saved.workspaces.map(\.key), "the relaunch overwrote the layout")
        XCTAssertEqual(rewritten.workspaces.first?.tabs.count, 2)
    }

    private func relaunch() async throws -> (AppDelegate, WindowController) {
        let relaunched = root.terminalServer()
        let delegate = try launch(relaunched)
        await waitUntil("the restored window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        return (delegate, try XCTUnwrap(delegate.windowsForTesting.first))
    }

    private func firstPane(of c: WindowController) throws -> PaneHandle {
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        return try XCTUnwrap(tab.paneHandles.first)
    }

    private func promptRows(_ surface: TerminalSurface) -> Int {
        guard let grid = surface.grid else { return 0 }
        return (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    func test_aPaneWhoseTerminalIsGone_startsAFreshShellInItsSavedFolder_withAFreshToken() async throws {
        let first = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).count == 1
        }
        let goneFound = try await liveTerminals(of: c)
        let gone = try XCTUnwrap(goneFound.first)
        let token = try firstPane(of: c).token
        let keys = workspaceKeys(c)
        await awaitAddresses(c)
        await quit(first)
        try await probe.connect()
        _ = try await probe.kill(gone.address)
        await waitUntil("the killed terminal to end", timeout: Self.serverTimeout) {
            try await liveTerminals(in: keys).isEmpty
        }

        let (_, restored) = try await relaunch()
        await waitUntil("a fresh terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: restored).count == 1
        }

        let freshFound = try await liveTerminals(of: restored)
        let fresh = try XCTUnwrap(freshFound.first)
        XCTAssertNotEqual(fresh.address, gone.address)
        XCTAssertEqual(fresh.cwd, gone.cwd, "the fresh shell did not start in the saved folder")
        XCTAssertGreaterThan(try firstPane(of: restored).token, token, "the fresh shell reused the gone shell's token")
    }

    func test_aPaneTerminalNoPaneNames_opensAsAFloatInItsTab_orInANewTab_andAScratchWithNoTabEnds() async throws {
        let first = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).count == 1
        }
        let workspace = try XCTUnwrap(workspaceKeys(c).first)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first))).key
        await awaitAddresses(c)
        await quit(first)
        let token = 9_000_000 + Int.random(in: 0..<100_000)
        try await probe.connect()
        let labeled = try await probe.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path,
                labels: [
                    ServerLabel.workspace: workspace, ServerLabel.tab: tab.uuidString, ServerLabel.pane: String(token),
                ]))
        let unlabeled = try await probe.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: [ServerLabel.pane: String(token + 1)]))
        let scratch = try await probe.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path,
                labels: [ServerLabel.workspace: workspace, ServerLabel.tool: ServerLabel.scratchTool]))

        let (_, restored) = try await relaunch()
        await waitUntil("both terminals placed", timeout: Self.serverTimeout) { restored.tabOrderForTesting.count == 2 }

        let tabs = try restored.tabOrderForTesting.map { try XCTUnwrap(restored.controllerForTesting(tab: $0)) }
        XCTAssertEqual(tabs.first?.key, tab)
        let float = try XCTUnwrap(tabs.first?.paneHandles.first { $0.location == .float })
        XCTAssertEqual(float.token, token, "the float did not keep the terminal's token")
        await waitUntil("the layout to name both terminals", timeout: Self.serverTimeout) {
            let named = try await self.storedLayout()?.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }
                .compactMap(\.terminal)
            return named.map { Set([labeled.address, unlabeled.address]).isSubset(of: $0) } == true
        }
        await waitUntil("the scratch terminal to end", timeout: Self.serverTimeout) {
            try await !self.probe.terminal(scratch.address).isLive
        }
    }

    private func launchedWindow(_ launched: AppDelegate? = nil) async throws -> (AppDelegate, WindowController) {
        let delegate = try launched ?? launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: c).count == 1
        }
        await waitUntil("the launch to finish restoring", timeout: Self.serverTimeout) {
            delegate.isRecordingLayoutForTesting
        }
        return (delegate, c)
    }

    private func startSleeper(
        _ argv: [String] = ["/bin/sleep", "300"], in cwd: URL? = nil, labels: [String: String] = [:]
    ) async throws -> ServerTerminal {
        try await probe.connect()
        return try await probe.run(
            TerminalRunRequest(argv: argv, cwd: (cwd ?? root.scratch).path, labels: labels))
    }

    private func recoveredWorkspace(in c: WindowController) -> WorkspaceID? {
        zip(c.workspaceIDsForTesting, c.workspaceNamesForTesting).first { $0.1 == "Recovered" }?.0
    }

    private func recoveredTabs(in c: WindowController) -> [TabController] {
        guard let id = recoveredWorkspace(in: c) else { return [] }
        return c.tabIDsForTesting(workspace: id).compactMap { c.controllerForTesting(tab: $0) }
    }

    private func confirmClose(in c: WindowController) throws {
        func descendants(of view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        let buttons = descendants(of: try XCTUnwrap(c.window.contentView)).compactMap { $0 as? AppButton }
        try XCTUnwrap(buttons.first { $0.title == "Close" }, "no confirmation to answer").performClick(nil)
    }

    func test_aLabeledTerminalStartedAfterLaunch_opensAsAFloatInItsTab() async throws {
        let (_, c) = try await launchedWindow()
        let workspace = try XCTUnwrap(workspaceKeys(c).first)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        let token = 9_000_000 + Int.random(in: 0..<100_000)

        let started = try await startSleeper(labels: [
            ServerLabel.workspace: workspace, ServerLabel.tab: tab.key.uuidString, ServerLabel.pane: String(token),
        ])

        await waitUntil("the terminal as a float in its tab", timeout: Self.serverTimeout) {
            tab.paneHandles.contains { $0.location == .float && $0.token == token }
        }
        await waitUntil("the float showing the terminal", timeout: Self.serverTimeout) {
            self.server.isShowing(started.address)
        }
        XCTAssertEqual(c.tabOrderForTesting.count, 1, "a terminal that names its tab opened a tab of its own")
        XCTAssertNil(recoveredWorkspace(in: c))
    }

    func test_unlabeledTerminalsStartedAfterLaunch_shareOneRecoveredWorkspace_andClosingItAsksThenEndsThem()
        async throws
    {
        let (_, c) = try await launchedWindow()
        let home = c.activeWorkspaceIDForTesting

        let first = try await startSleeper()
        let second = try await startSleeper()

        await waitUntil("both terminals as tabs in Recovered", timeout: Self.serverTimeout) {
            self.recoveredTabs(in: c).count == 2
        }
        XCTAssertEqual(c.workspaceIDsForTesting.count, 2, "each terminal got a workspace of its own")
        XCTAssertEqual(c.activeWorkspaceIDForTesting, home, "a placed terminal took the screen")
        await waitUntil("both terminals showing", timeout: Self.serverTimeout) {
            self.server.isShowing(first.address) && self.server.isShowing(second.address)
        }
        await waitUntil("both panes to read busy", timeout: Self.serverTimeout) {
            self.recoveredTabs(in: c).allSatisfy { $0.allSurfaces.contains(where: \.isBusy) }
        }

        c.requestCloseWorkspace(id: try XCTUnwrap(recoveredWorkspace(in: c)))
        XCTAssertTrue(c.isConfirmOpen, "closing Recovered with running terminals did not ask")
        try confirmClose(in: c)

        await waitUntil("both terminals to end", timeout: Self.serverTimeout) {
            let (one, two) = try await (self.probe.terminal(first.address), self.probe.terminal(second.address))
            return !one.isLive && !two.isLive
        }
        XCTAssertEqual(c.workspaceIDsForTesting, [home])
    }

    func test_anUnlabeledTerminalInsideConfiguredWorkspaces_opensAsATabInTheDeepestOne() async throws {
        let (_, c) = try await launchedWindow()
        let outer = root.scratch.appendingPathComponent("outer")
        let inner = outer.appendingPathComponent("inner")
        let source = inner.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let home = c.activeWorkspaceIDForTesting
        c.openWorkspaceForTesting(Workspace(title: "Outer", path: outer, tabs: [.init()], env: [:]))
        c.openWorkspaceForTesting(Workspace(title: "Inner", path: inner, tabs: [.init()], env: [:]))
        c.activateWorkspaceForTesting(home)
        let innerID = try XCTUnwrap(c.workspaceIDsForTesting.last)

        let started = try await startSleeper(in: source)

        await waitUntil("the terminal as a second tab in Inner", timeout: Self.serverTimeout) {
            c.tabIDsForTesting(workspace: innerID).count == 2 && self.server.isShowing(started.address)
        }
        XCTAssertNil(recoveredWorkspace(in: c), "a terminal inside a configured workspace went to Recovered")
        XCTAssertEqual(c.workspaceIDsForTesting.map { c.tabIDsForTesting(workspace: $0).count }, [1, 1, 2])
    }

    func test_aTerminalStillEndingAfterItsPaneClosed_isNotPlacedAgain() async throws {
        let (_, c) = try await launchedWindow()
        let stubborn = try await startSleeper(["/bin/sh", "-c", "trap '' HUP TERM; exec /bin/sleep 300"])
        await waitUntil("the terminal in Recovered", timeout: Self.serverTimeout) {
            self.server.isShowing(stubborn.address)
        }
        let tab = try XCTUnwrap(recoveredWorkspace(in: c).flatMap { c.tabIDsForTesting(workspace: $0).first })

        c.closeTabForTesting(tab: tab)
        await waitUntil("the closed pane's terminal held back while it ends", timeout: Self.serverTimeout) {
            self.server.isWithheld(stubborn.address)
        }
        let next = try await startSleeper()

        await waitUntil("the next terminal in Recovered", timeout: Self.serverTimeout) {
            self.server.isShowing(next.address)
        }
        XCTAssertFalse(server.isShowing(stubborn.address), "a terminal the app is ending came back as a tab")
        XCTAssertEqual(recoveredTabs(in: c).count, 1)
        await waitUntil("the closed terminal to end", timeout: Self.serverTimeout) {
            try await !self.probe.terminal(stubborn.address).isLive
        }
    }

    func test_aTerminalThatEndedBeforeItsAdoptionAttached_leavesNoShellBehind() async throws {
        let delegate = try launch(server)
        let (_, c) = try await launchedWindow(delegate)
        let gone = LiveTerminal(address: "t999999", cwd: root.scratch.path, labels: [:])

        delegate.restoreLayoutForTesting(load: { nil }, live: { [gone] }, budget: 5)

        await waitUntil("the listed terminal placed, then its tab closed", timeout: Self.serverTimeout) {
            delegate.windowsForTesting.count == 2
                && delegate.windowsForTesting.allSatisfy { self.recoveredWorkspace(in: $0) == nil }
        }
        for window in delegate.windowsForTesting { await awaitAddresses(window) }
        try await probe.connect()
        let live = try await probe.terminals().filter(\.isLive)
        XCTAssertEqual(live.count, 2, "a shell started in place of the terminal that ended")
        XCTAssertNil(recoveredWorkspace(in: c))
    }

    func test_whileAnotherInstanceOfTheFlavorRuns_itsTerminalsAreNotPlaced() async throws {
        let lock = root.url.appendingPathComponent("instances.lock").path
        let delegate = try launch(server)
        delegate.setFlavorInstancesForTesting(FlavorInstances(path: lock))
        let (_, c) = try await launchedWindow(delegate)
        var other = FlavorInstances(path: lock)
        XCTAssertNotNil(other, "precondition: a second instance holds the flavor's lock")

        let theirs = try await startSleeper()
        server.onTerminalsAppeared?()
        await waitUntil("the placement pass to finish", timeout: Self.serverTimeout) {
            !delegate.isPlacingAppearedTerminalsForTesting
        }
        XCTAssertFalse(server.isShowing(theirs.address), "another instance's terminal opened as a tab here")
        XCTAssertNil(recoveredWorkspace(in: c))

        other = nil
        let later = try await startSleeper()
        await waitUntil("both terminals placed once this is the only instance", timeout: Self.serverTimeout) {
            self.server.isShowing(theirs.address) && self.server.isShowing(later.address)
        }
    }

    func test_anUnlabeledTerminalFoundAtLaunch_opensInRecovered_andTheNextLaunchAddsToThatWorkspace() async throws {
        let (first, _) = try await launchedWindow()
        await quit(first)
        let early = try await startSleeper()

        let (second, restored) = try await relaunch()
        await waitUntil("the terminal in Recovered", timeout: Self.serverTimeout) {
            self.recoveredTabs(in: restored).count == 1
        }
        await waitUntil("the layout to name the terminal", timeout: Self.serverTimeout) {
            let named = try await self.storedLayout()?.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }
            return named?.compactMap(\.terminal).contains(early.address) == true
        }
        await quit(second)
        let late = try await startSleeper()

        let (third, again) = try await relaunch()
        await waitUntil("both terminals in Recovered", timeout: Self.serverTimeout) {
            self.recoveredTabs(in: again).count == 2
        }
        XCTAssertEqual(again.workspaceNamesForTesting.filter { $0 == "Recovered" }.count, 1)
        await waitUntil("both terminals showing", timeout: Self.serverTimeout) {
            let surfaces = self.recoveredTabs(in: again).flatMap(\.allSurfaces)
            return Set(surfaces.compactMap { third.terminalServer?.address(of: $0) }) == [early.address, late.address]
        }
    }

    private func relaunchWithAScratchCommandRunning() async throws -> (AppDelegate, WindowController, String) {
        let first = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let surface = try XCTUnwrap(c.floatsForTesting.shownSurface)
        await waitUntil("the Scratch shell's prompt", timeout: Self.serverTimeout) {
            self.promptRows(surface) >= 1 && !surface.isBusy
        }
        surface.paste("echo zen-$((6 * 7)); sleep 300")
        surface.submit()
        await waitUntil("the Scratch command's output", timeout: Self.serverTimeout) {
            surface.text(lastLines: 20)?.contains("zen-42") == true
        }
        await waitUntil("the Scratch terminal's address", timeout: Self.serverTimeout) {
            self.server.address(of: surface) != nil
        }
        let address = try XCTUnwrap(server.address(of: surface))
        await awaitAddresses(c)
        await quit(first)
        try await probe.connect()
        let resizing = try await probe.attach(address, columns: 120, rows: 40) { _ in }
        await waitUntil("the Scratch terminal at another size", timeout: Self.serverTimeout) {
            try await self.probe.terminal(address).columns == 120
        }
        resizing.detach()

        let (second, restored) = try await relaunch()
        await waitUntil("the adopted Scratch", timeout: Self.serverTimeout) {
            restored.dockForTesting.scratchActivityForTesting
        }
        return (second, restored, address)
    }

    func test_aCommandRunningInScratchSurvivesARelaunch_takesItsCardsSizeHidden_andShowsWhenScratchOpensAgain()
        async throws
    {
        let (delegate, restored, address) = try await relaunchWithAScratchCommandRunning()
        let relaunched = try XCTUnwrap(delegate.terminalServer)
        let floats = restored.floatsForTesting
        let hidden = try XCTUnwrap(floats.surfaceID(ToolFloat.scratch.id).flatMap(floats.surface))
        XCTAssertEqual(relaunched.address(of: hidden), address, "the relaunch did not reattach the Scratch terminal")
        await waitUntil("the hidden Scratch's attached screen", timeout: Self.serverTimeout) {
            hidden.text(lastLines: 20)?.contains("zen-42") == true
        }
        let hiddenSize = [hidden.cellMetrics?.columns, hidden.cellMetrics?.rows]
        await waitUntil("the server to hold the hidden Scratch's size", timeout: Self.serverTimeout) {
            let terminal = try await self.probe.terminal(address)
            return [terminal.columns, terminal.rows] == hiddenSize
        }

        restored.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let shown = try XCTUnwrap(floats.shownSurface)
        XCTAssertTrue(shown === hidden, "Scratch started a fresh shell")
        await waitUntil("the reattached Scratch screen", timeout: Self.serverTimeout) {
            shown.text(lastLines: 20)?.contains("zen-42") == true
        }
        restored.window.contentView?.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(shown.view as? GhosttyHostView)
        await waitUntil("the shown Scratch to push its card's frame", timeout: Self.serverTimeout) {
            host.bounds.size != .zero && host.lastPushedFrameForTesting == host.bounds.size
        }

        XCTAssertEqual(
            [shown.cellMetrics?.columns, shown.cellMetrics?.rows], hiddenSize,
            "the hidden Scratch held a size other than its card's")
    }

    func test_closingTheTabOfABusyAdoptedScratchWarns() async throws {
        let (_, restored, _) = try await relaunchWithAScratchCommandRunning()
        let kept = try XCTUnwrap(restored.tabOrderForTesting.first)
        await waitUntil("the adopted Scratch to read busy", timeout: Self.serverTimeout) {
            restored.floatsForTesting.isBusy(ToolFloat.scratch.id)
        }
        restored.newTabForTesting()
        restored.selectTab(kept)

        restored.handle(.closeTab)

        XCTAssertTrue(restored.isConfirmOpen, "closing a tab with a busy Scratch did not warn")
    }

    func test_closingTheTabOfAnAdoptedScratchEndsItsTerminal() async throws {
        let (_, restored, address) = try await relaunchWithAScratchCommandRunning()
        let kept = try XCTUnwrap(restored.tabOrderForTesting.first)
        restored.newTabForTesting()

        restored.closeTabForTesting(tab: kept)
        XCTAssertEqual(restored.tabOrderForTesting.count, 1, "the window closed, not the tab")

        await waitUntil("the adopted Scratch terminal to end", timeout: Self.serverTimeout) {
            try await !self.probe.terminal(address).isLive
        }
    }

    func test_aSecondInstanceOfTheFlavor_startsItsOwnShells_andLeavesTheFirstOnesTerminalsAndLayoutAlone()
        async throws
    {
        let first = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: c).count == 1
        }
        await waitUntil("the layout to name it", timeout: Self.serverTimeout) {
            try await self.storedLayout()?.workspaces.first?.tabs.first?.terminals.first?.terminal != nil
        }
        let shownFound = try await liveTerminals(of: c)
        let shown = try XCTUnwrap(shownFound.first)

        let second = root.terminalServer()
        let other = try launch(second, ownsServerTerminals: false)
        await waitUntil("the second instance's window", timeout: Self.serverTimeout) {
            !other.windowsForTesting.isEmpty
        }
        let opened = try XCTUnwrap(other.windowsForTesting.first)
        await waitUntil("its own terminal", timeout: Self.serverTimeout) {
            try await liveTerminals(of: opened).count == 1
        }

        let surface = try XCTUnwrap(opened.anyTerminalSurface)
        XCTAssertNotEqual(
            second.address(of: surface), shown.address, "the second instance took the first one's terminal")
        XCTAssertFalse(second.isShowing(shown.address))
        XCTAssertEqual(other.windowsForTesting.count, 1)
        XCTAssertFalse(other.isRecordingLayoutForTesting, "the second instance records over the first one's layout")
        let stored = try await storedLayout()?.workspaces.flatMap(\.tabs).flatMap(\.terminals).map(\.terminal)
        XCTAssertEqual(stored, [shown.address])
    }

    func test_closingTheLastWindowWithAProgramRunning_asksNothing_andReopeningReattachesItsTerminal() async throws {
        let delegate = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        await waitUntil("the layout recording", timeout: Self.serverTimeout) { delegate.isRecordingLayoutForTesting }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await waitUntil("the shell's foreground", timeout: Self.serverTimeout) {
            surface.foregroundProcessGroupID.map { ForegroundGroup.isShell($0) } ?? false
        }
        surface.paste("sleep 300")
        surface.submit()
        await waitUntil("sleep in the foreground", timeout: Self.serverTimeout) { surface.isBusy }
        await awaitAddresses(c)
        let started = try await liveTerminals(of: c).map(\.address)
        let keys = workspaceKeys(c)

        c.window.performClose(nil)

        XCTAssertFalse(c.isConfirmOpen, "closing the last window asked about a program it keeps running")
        XCTAssertTrue(delegate.windowsForTesting.isEmpty, "the last window stayed open")
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        await waitUntil("the reopened window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        let reopened = try XCTUnwrap(delegate.windowsForTesting.first)
        XCTAssertEqual(workspaceKeys(reopened), keys, "the reopened window lost the last window's workspace")
        await waitUntil("the pane to reattach to its terminal", timeout: Self.serverTimeout) {
            reopened.anyTerminalSurface.flatMap { self.server.address(of: $0) } == started.first
        }
        let shown = try await liveTerminals(of: reopened).map(\.address)
        XCTAssertEqual(shown, started, "the close ended the terminal, so the reopen started a fresh one")
    }

    func test_clickingAWindowlessAgentsBanner_reopensOnItsPane() async throws {
        let delegate = try launch(server)
        await waitUntil("the launch window", timeout: Self.serverTimeout) { !delegate.windowsForTesting.isEmpty }
        await waitUntil("the layout recording", timeout: Self.serverTimeout) { delegate.isRecordingLayoutForTesting }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        let agent = try XCTUnwrap(c.anyTerminalSurface)
        c.newTabForTesting()
        await awaitAddresses(c)
        let address = try XCTUnwrap(server.address(of: agent))

        c.window.performClose(nil)
        XCTAssertTrue(delegate.windowsForTesting.isEmpty, "precondition: no window is open")
        AgentNotifier.shared.onActivate?(.terminal(address))

        await waitUntil("the reopened window to focus the agent's pane", timeout: Self.serverTimeout) {
            guard let reopened = delegate.windowsForTesting.first else { return false }
            return reopened.anyTerminalSurface.flatMap { self.server.address(of: $0) } == address
        }
    }
}
