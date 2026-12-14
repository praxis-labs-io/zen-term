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

    private func relaunch() async throws -> (AppDelegate, WindowController) {
        let delegate = try launch(root.terminalServer())
        return (delegate, try await firstWindow(of: delegate, "the restored window"))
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
