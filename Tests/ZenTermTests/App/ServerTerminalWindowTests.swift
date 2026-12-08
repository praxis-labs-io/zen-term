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
    private static let serverTimeout = TestServerRoot.answerTimeout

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
        delegate.layoutLoadBudget.clock = ManualClock()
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
        let savedAddresses = saved.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal)
        let reattached = try await liveTerminals(of: restored).map(\.address)
        XCTAssertEqual(Set(reattached), Set(savedAddresses), "quit ended the terminals, so the relaunch started fresh")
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

    private func promptRows(_ surface: TerminalSurface) -> Int {
        guard let grid = surface.grid else { return 0 }
        return (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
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

    func test_unlabeledTerminalsStartedAfterLaunch_shareOneRecoveredWorkspace_andClosingItAsksThenEndsThem()
        async throws
    {
        let (_, c) = try await launchedWindow()
        let home = c.activeWorkspaceIDForTesting

        try await probe.connect()
        let sleeper = TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: [:])
        let first = try await probe.run(sleeper)
        let second = try await probe.run(sleeper)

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

    func test_aLabeledTerminalStartedAfterLaunch_opensAsAFloatInItsTab() async throws {
        let (_, c) = try await launchedWindow()
        let workspace = try XCTUnwrap(workspaceKeys(c).first)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        let token = 9_000_000 + Int.random(in: 0..<100_000)

        try await probe.connect()
        let started = try await probe.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path,
                labels: [
                    ServerLabel.workspace: workspace, ServerLabel.tab: tab.key.uuidString,
                    ServerLabel.pane: String(token),
                ]))

        await waitUntil("the terminal as a float in its tab", timeout: Self.serverTimeout) {
            tab.paneHandles.contains { $0.location == .float && $0.token == token }
        }
        await waitUntil("the float showing the terminal", timeout: Self.serverTimeout) {
            self.server.isShowing(started.address)
        }
        XCTAssertEqual(c.tabOrderForTesting.count, 1, "a terminal that names its tab opened a tab of its own")
        XCTAssertNil(recoveredWorkspace(in: c))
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

    func test_aCommandRunningInScratchSurvivesARelaunch_showsWhenScratchOpensAgain_andItsTabsCloseWarnsThenEndsIt()
        async throws
    {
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
        let relaunched = try XCTUnwrap(second.terminalServer)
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

        let kept = try XCTUnwrap(restored.tabOrderForTesting.first)
        await waitUntil("the adopted Scratch to read busy", timeout: Self.serverTimeout) {
            restored.floatsForTesting.isBusy(ToolFloat.scratch.id)
        }
        restored.newTabForTesting()
        restored.selectTab(kept)
        restored.handle(.closeTab)
        XCTAssertTrue(restored.isConfirmOpen, "closing a tab with a busy adopted Scratch did not warn")
        try confirmClose(in: restored)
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
            surface.foreground?.atShell ?? false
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
