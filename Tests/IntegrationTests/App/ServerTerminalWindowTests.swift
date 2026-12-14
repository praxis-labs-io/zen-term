import AgentSetup
import AppKit
import LayoutKit
import ServerKit
import ServerTestSupport
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm
@testable import ZenTermAppTestSupport

// Session persistence end to end: the app launches through AppDelegate on a zen-server of the test's own.
@Suite(
    .serialized,
    .leakChecked,
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"),
    .testServer)
@MainActor
final class ServerTerminalWindowTests {
    // A hang guard for a wait on the test's own server, which a loaded CI machine answers slowly.
    private static let serverTimeout = TestServerRoot.answerTimeout

    private let root: TestServerRoot
    private let server: TerminalServer
    private let probe: ServerConnection
    private let originalConfig = GeneralConfig.current
    private let originalOverride = TerminalSurfaceFactory.makeOverride
    private let viewsSuite = "zenterm-server-views-\(UUID().uuidString)"
    private var delegates: [AppDelegate] = []
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalClock = WindowController.clock
    private let agentFolders = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-server-agents-\(UUID().uuidString)")

    init() throws {
        root = try #require(TestServerRoot.current)
        server = root.terminalServer()
        probe = ServerConnection(endpoint: root.endpoint)
        try FileManager.default.createDirectory(at: zshConfig, withIntermediateDirectories: true)
        var general = GeneralConfig.builtIn
        general.shell = try zshReadingTestConfig().path
        GeneralConfig.setCurrentForTesting(general)
        TerminalSurfaceFactory.makeOverride = { GhosttySurface() }
        Motion.isReduceMotionEnabled = { true }
        WindowController.clock = ManualClock()
        GitRepoStatus.resetForTesting()
        _ = FakeRunner.install()
        WorktreeStore.isRemovedOverrideForTesting = { _ in false }
        for agent in ManagedAgent.allCases {
            var environment = ["HOME": agentFolders.path]
            if let key = agent.configEnvironmentKey {
                environment[key] = agentFolders.appendingPathComponent(agent.rawValue).path
            }
            AgentCodeSetup.testEnvironments[agent] = environment
        }
    }

    isolated deinit {
        for c in delegates.flatMap(\.windowsForTesting) {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        UserDefaults().removePersistentDomain(forName: viewsSuite)
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        AgentNotifier.shared.onActivate = nil
        probe.close()
        for window in NSApplication.shared.windows {
            window.isReleasedWhenClosed = false
            window.close()
        }
        Motion.isReduceMotionEnabled = originalReduceMotion
        WindowController.clock = originalClock
        GitRepoStatus.resetForTesting()
        MachineCommand.runOverrideForTesting = nil
        WorktreeStore.isRemovedOverrideForTesting = nil
        for agent in ManagedAgent.allCases { AgentCodeSetup.testEnvironments[agent] = nil }
        try? FileManager.default.removeItem(at: agentFolders)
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

    private func launch(_ server: TerminalServer, ownsServerTerminals: Bool = true) throws -> AppDelegate {
        let defaults = try #require(UserDefaults(suiteName: viewsSuite))
        let delegate = AppDelegate(
            windowFrames: WindowFrameMemory(defaults: defaults), layoutViews: LayoutViewMemory(defaults: defaults))
        delegates.append(delegate)
        delegate.layoutLoadBudget.clock = ManualClock()
        delegate.terminalServer = server
        delegate.openLaunchWindowsForTesting(ownsServerTerminals: ownsServerTerminals)
        return delegate
    }

    private func firstWindow(
        of delegate: AppDelegate, _ description: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> WindowController {
        await waitUntil(description, timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            !delegate.windowsForTesting.isEmpty
        }
        let first = delegate.windowsForTesting.first
        return try #require(first, sourceLocation: sourceLocation)
    }

    private func quit(_ delegate: AppDelegate, sourceLocation: SourceLocation = #_sourceLocation) async {
        var finished = false
        delegate.quitTeardownForTesting { finished = true }
        await waitUntil("quit teardown completed", timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            finished
        }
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

    private func launchedWindow(_ launched: AppDelegate? = nil) async throws -> (AppDelegate, WindowController) {
        let delegate = try launched ?? launch(server)
        let c = try await firstWindow(of: delegate, "the launch window")
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: c).count == 1
        }
        await waitUntil("the launch to finish restoring", timeout: Self.serverTimeout) {
            delegate.isRecordingLayoutForTesting
        }
        return (delegate, c)
    }

    private func relaunch() async throws -> (AppDelegate, WindowController) {
        let delegate = try launch(root.terminalServer())
        return (delegate, try await firstWindow(of: delegate, "the restored window"))
    }

    private func promptRows(_ surface: TerminalSurface) -> Int {
        guard let grid = surface.grid else { return 0 }
        return (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    private func recoveredWorkspace(in c: WindowController) -> WorkspaceID? {
        zip(c.workspaceIDsForTesting, c.workspaceNamesForTesting).first { $0.1 == "Recovered" }?.0
    }

    private func confirmClose(in c: WindowController) throws {
        func descendants(of view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        let content = c.window.contentView
        let buttons = descendants(of: try #require(content)).compactMap { $0 as? AppButton }
        let found = buttons.first { $0.title == "Close" }
        let close = try #require(found, "no confirmation to answer")
        let action = try #require(close.action)
        NSApp.sendAction(action, to: close.target, from: close)
    }

    @Test func aShellRunsInALabeledServerTerminal_andQuitWouldNotAsk() async throws {
        let (_, c) = try await launchedWindow()

        let live = try await liveTerminals(of: c)
        let terminal = try #require(live.first)
        #expect(terminal.argv.first == GeneralConfig.current.shell)
        let firstTab = c.tabOrderForTesting.first.flatMap { c.controllerForTesting(tab: $0) }
        let tab = try #require(firstTab)
        let workspace = workspaceKeys(c).first
        let tabKey = tab.key.uuidString
        let paneToken = tab.paneHandles.first.map { String($0.token) }
        #expect(terminal.labels[ServerLabel.workspace] == workspace)
        #expect(terminal.labels[ServerLabel.tab] == tabKey)
        #expect(terminal.labels[ServerLabel.pane] == paneToken)
        let anySurface = c.anyTerminalSurface
        let surface = try #require(anySurface)
        await waitUntil("the shell's output on screen", timeout: Self.serverTimeout) {
            !(surface.activeScreenText ?? "").allSatisfy(\.isWhitespace)
        }
        let quitWouldAsk = c.quitWouldStopWork(outside: server)
        #expect(!quitWouldAsk, "quit would ask about a pane it keeps running")
    }

    @Test func aRelaunchRestoresTheLayoutQuitSaved_andItsFirstWriteKeepsIt() async throws {
        let first = try launch(server)
        let c = try await firstWindow(of: first, "the launch window")
        c.handle(.splitVertical)
        c.newTabForTesting()
        await waitUntil("three terminals", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: c).count == 3
        }
        await awaitAddresses(c)
        await quit(first)
        let savedStored = try await storedLayout()
        let saved = try #require(savedStored)

        let relaunched = root.terminalServer()
        let second = try launch(relaunched)
        let restored = try await firstWindow(of: second, "the restored window")

        let windowCount = second.windowsForTesting.count
        #expect(windowCount == 1)
        let restoredLayout = restored.layout(address: { _ in nil }).first
        let workspace = try #require(restoredLayout)
        #expect(workspace.key == saved.workspaces.first?.key)
        try #require(workspace.tabs.count == 2)
        guard case .split = workspace.tabs[0].panes else {
            Issue.record("the split did not come back")
            return
        }
        let restoredView = restored.layoutView(address: { relaunched.address(of: $0) }).workspaces.first
        let view = try #require(restoredView)
        #expect(view.activeTab == saved.workspaces.first?.tabs[1].key, "the active tab did not come back")
        guard case .split(_, _, _, .leaf(let focused))? = saved.workspaces.first?.tabs[0].panes else {
            Issue.record("the saved split has no second pane")
            return
        }
        #expect(view.tabs.first?.focusedPane == focused.terminal, "the split's focused pane did not come back")
        await waitUntil("the restored panes' terminals", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: restored).count == 3
        }
        let savedAddresses = saved.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal)
        let reattached = try await liveTerminals(of: restored).map(\.address)
        #expect(Set(reattached) == Set(savedAddresses), "quit ended the terminals, so the relaunch started fresh")
        await waitUntil("the relaunch's own write", timeout: Self.serverTimeout) {
            let stored = try await self.storedLayout()
            let addresses = stored?.workspaces.first?.tabs.compactMap { tab -> String? in
                guard case .leaf(let pane) = tab.panes else { return nil }
                return pane.terminal
            }
            let live = try await self.liveTerminals(of: restored).map(\.address)
            return addresses?.allSatisfy(live.contains) == true && addresses?.isEmpty == false
        }
        let rewrittenStored = try await storedLayout()
        let rewritten = try #require(rewrittenStored)
        #expect(rewritten.workspaces.map(\.key) == saved.workspaces.map(\.key), "the relaunch overwrote the layout")
        #expect(rewritten.workspaces.first?.tabs.count == 2)
    }

    @Test func aTerminalThatEndedBeforeItsAdoptionAttached_leavesNoShellBehind() async throws {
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
        #expect(live.count == 2, "a shell started in place of the terminal that ended")
        let recovered = recoveredWorkspace(in: c)
        #expect(recovered == nil)
    }

    @Test func aCommandRunningInScratchSurvivesARelaunch_showsWhenScratchOpensAgain_andItsTabsCloseWarnsThenEndsIt()
        async throws
    {
        let first = try launch(server)
        let c = try await firstWindow(of: first, "the launch window")
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratchSurface = c.floatsForTesting.shownSurface
        let surface = try #require(scratchSurface)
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
        let scratchAddress = server.address(of: surface)
        let address = try #require(scratchAddress)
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
        let relaunchedServer = second.terminalServer
        let relaunched = try #require(relaunchedServer)
        let floats = restored.floatsForTesting
        let hiddenScratch = floats.surfaceID(ToolFloat.scratch.id).flatMap(floats.surface)
        let hidden = try #require(hiddenScratch)
        let hiddenAddress = relaunched.address(of: hidden)
        #expect(hiddenAddress == address, "the relaunch did not reattach the Scratch terminal")
        await waitUntil("the hidden Scratch's attached screen", timeout: Self.serverTimeout) {
            hidden.text(lastLines: 20)?.contains("zen-42") == true
        }
        let hiddenLinkSize = relaunched.linkForTesting(of: hidden)?.size
        let hiddenOwn = try #require(hiddenLinkSize, "the hidden Scratch reported no size of its own")
        let hiddenSize = [hiddenOwn.columns, hiddenOwn.rows]
        let whileHidden = try await probe.terminal(address)
        #expect([whileHidden.columns, whileHidden.rows] != hiddenSize, "the hidden Scratch set its terminal's size")

        restored.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let shownScratch = floats.shownSurface
        let shown = try #require(shownScratch)
        let sameShell = shown === hidden
        #expect(sameShell, "Scratch started a fresh shell")
        await waitUntil("the reattached Scratch screen", timeout: Self.serverTimeout) {
            shown.text(lastLines: 20)?.contains("zen-42") == true
        }
        restored.window.contentView?.layoutSubtreeIfNeeded()
        let shownHost = shown.view as? GhosttyHostView
        let host = try #require(shownHost)
        await waitUntil("the shown Scratch to push its card's frame", timeout: Self.serverTimeout) {
            host.bounds.size != .zero && host.lastPushedFrameForTesting == host.bounds.size
        }
        let shownOwn = relaunched.linkForTesting(of: shown)?.size
        let shownSize = [shownOwn?.columns, shownOwn?.rows]
        #expect(shownSize == hiddenSize, "the hidden Scratch held a size other than its card's")
        await waitUntil("the shown Scratch to set its terminal's size", timeout: Self.serverTimeout) {
            let terminal = try await self.probe.terminal(address)
            return [terminal.columns, terminal.rows] == shownSize
        }
        await waitUntil("the shown Scratch to draw its own grid", timeout: Self.serverTimeout) {
            [shown.cellMetrics?.columns, shown.cellMetrics?.rows] == shownSize
        }

        let firstTab = restored.tabOrderForTesting.first
        let kept = try #require(firstTab)
        await waitUntil("the adopted Scratch to read busy", timeout: Self.serverTimeout) {
            restored.floatsForTesting.isBusy(ToolFloat.scratch.id)
        }
        restored.newTabForTesting()
        restored.selectTab(kept)
        restored.handle(.closeTab)
        let asked = restored.isConfirmOpen
        #expect(asked, "closing a tab with a busy adopted Scratch did not warn")
        try confirmClose(in: restored)
        let tabCount = restored.tabOrderForTesting.count
        #expect(tabCount == 1, "the window closed, not the tab")
        await waitUntil("the adopted Scratch terminal to end", timeout: Self.serverTimeout) {
            try await !self.probe.terminal(address).isLive
        }
    }

    @Test func aSecondInstanceOfTheFlavor_startsItsOwnShells_andLeavesTheFirstOnesTerminalsAndLayoutAlone()
        async throws
    {
        let first = try launch(server)
        let c = try await firstWindow(of: first, "the launch window")
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: c).count == 1
        }
        await waitUntil("the layout to name it", timeout: Self.serverTimeout) {
            try await self.storedLayout()?.workspaces.first?.tabs.first?.terminals.first?.terminal != nil
        }
        let shownFound = try await liveTerminals(of: c)
        let shown = try #require(shownFound.first)

        let second = root.terminalServer()
        let other = try launch(second, ownsServerTerminals: false)
        let opened = try await firstWindow(of: other, "the second instance's window")
        await waitUntil("its own terminal", timeout: Self.serverTimeout) {
            try await self.liveTerminals(of: opened).count == 1
        }

        let anySurface = opened.anyTerminalSurface
        let surface = try #require(anySurface)
        let openedAddress = second.address(of: surface)
        #expect(openedAddress != shown.address, "the second instance took the first one's terminal")
        let showsFirsts = second.isShowing(shown.address)
        #expect(!showsFirsts)
        let windowCount = other.windowsForTesting.count
        #expect(windowCount == 1)
        let records = other.isRecordingLayoutForTesting
        #expect(!records, "the second instance records over the first one's layout")
        let stored = try await storedLayout()?.workspaces.flatMap(\.tabs).flatMap(\.terminals).map(\.terminal)
        #expect(stored == [shown.address])
    }

    @Test func closingTheLastWindowWithAProgramRunning_asksNothing_andReopeningReattachesItsTerminal() async throws {
        let delegate = try launch(server)
        let c = try await firstWindow(of: delegate, "the launch window")
        await waitUntil("the layout recording", timeout: Self.serverTimeout) { delegate.isRecordingLayoutForTesting }
        let anySurface = c.anyTerminalSurface
        let surface = try #require(anySurface)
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

        let asked = c.isConfirmOpen
        #expect(!asked, "closing the last window asked about a program it keeps running")
        let windowsLeft = delegate.windowsForTesting.count
        #expect(windowsLeft == 0, "the last window stayed open")
        let handled = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        #expect(!handled)
        let reopened = try await firstWindow(of: delegate, "the reopened window")
        let reopenedKeys = workspaceKeys(reopened)
        #expect(reopenedKeys == keys, "the reopened window lost the last window's workspace")
        await waitUntil("the pane to reattach to its terminal", timeout: Self.serverTimeout) {
            reopened.anyTerminalSurface.flatMap { self.server.address(of: $0) } == started.first
        }
        let shown = try await liveTerminals(of: reopened).map(\.address)
        #expect(shown == started, "the close ended the terminal, so the reopen started a fresh one")
    }
}
