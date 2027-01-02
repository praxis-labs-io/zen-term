import AgentSetup
import AppKit
import ControlProtocol
import LayoutKit
import ServerKit
import ServerTestSupport
import Testing
import WorktreeKit
import ZenTermCore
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
    private let originalConfig = LoadedConfig.current
    private let originalOverride = TerminalSurfaceFactory.makeOverride
    private let viewsDefaults: UserDefaults
    private var delegates: [AppDelegate] = []
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalClock = WindowController.clock
    private let originalNotice = UserDefaults.standard.object(forKey: LastWindowNotice.shownKey)
    private let agentFolders = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-server-agents-\(UUID().uuidString)")

    init() throws {
        viewsDefaults = try TemporaryDefaults.make()
        root = try #require(TestServerRoot.current)
        server = root.terminalServer()
        probe = root.connection(adding: ["HC_FOREGROUND_MS": "50"])
        try FileManager.default.createDirectory(at: zshConfig, withIntermediateDirectories: true)
        var general = GeneralConfig.builtIn
        general.shell = try zshReadingTestConfig().path
        AppConfig.state.general = general
        TerminalSurfaceFactory.makeOverride = { GhosttySurface(screen: .alwaysOn) }
        Motion.isReduceMotionEnabled = { true }
        WindowController.clock = ManualClock()
        UserDefaults.standard.set(true, forKey: LastWindowNotice.shownKey)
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
        TerminalSurfaceFactory.makeOverride = originalOverride
        AppConfig.state.config = originalConfig
        AgentNotifier.shared.onActivate = nil
        probe.close()
        for window in NSApplication.shared.windows {
            window.isReleasedWhenClosed = false
            window.close()
        }
        Motion.isReduceMotionEnabled = originalReduceMotion
        WindowController.clock = originalClock
        UserDefaults.standard.set(originalNotice, forKey: LastWindowNotice.shownKey)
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

    private func launch(_ server: TerminalServer, ownsServerTerminals: Bool = true) -> AppDelegate {
        let delegate = AppDelegate(
            windowFrames: WindowFrameMemory(defaults: viewsDefaults),
            layoutViews: LayoutViewMemory(defaults: viewsDefaults))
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

    @Test func closingTheLastWindowWithAProgramRunning_asksNothing_andReopeningReattachesItsTerminal() async throws {
        try await probe.connect()
        let delegate = launch(server)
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
        await waitUntil("the window's layout to have its terminal", timeout: Self.serverTimeout) {
            let stored = try await self.storedLayout()
            return stored?.workspaces.flatMap(\.tabs).flatMap(\.terminals).compactMap(\.terminal) == started
        }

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
    private func send(
        _ command: ControlCommand, _ args: ControlArgs, from pane: Int, in c: WindowController
    ) async -> ControlReply {
        await withCheckedContinuation { answer in
            ControlResponder(
                windows: { [c] }, keyWindow: { c }, terminalAddress: { [server] in server.address(of: $0) }
            ).respond(
                to: ControlRequest(
                    id: 1, cmd: command, args: args, caller: ControlCaller(pane: pane, cwd: root.scratch.path))
            ) { answer.resume(returning: $0) }
        }
    }

    private func listedPages(_ c: WindowController) -> [String: ListResult.Pane] {
        let panes = c.listing().workspaces.flatMap(\.tabs).flatMap(\.panes).filter { $0.kind == "page" }
        return Dictionary(panes.map { ($0.name ?? "", $0) }) { first, _ in first }
    }

    @Test func anAgentKeepsItsPagesThroughARelaunch_andTheyCloseWhenItsTerminalEnds() async throws {
        try await probe.connect()
        let delegate = launch(server)
        let c = try await firstWindow(of: delegate, "the launch window")
        await awaitAddresses(c)
        let surface = try #require(c.anyTerminalSurface)
        let agent = try #require(c.activeController?.paneHandles.first?.token)
        surface.paste(#"sh -c 'printf "\033]7501;state=working:app=claude-code\033\\\\"; sleep 300'"#)
        surface.submit()
        await waitUntil("the agent's report", timeout: Self.serverTimeout) { c.agentPane(atOrAbove: agent) == agent }
        let address = try #require(server.address(of: surface))
        let persistent = try #require(server.persistentAddress(of: surface))
        let file = root.scratch.appendingPathComponent("page.html")
        try Data("<p>ready</p>".utf8).write(to: file)
        for args in [
            ControlArgs(dir: .right, name: "spec", address: file.path),
            ControlArgs(name: "draft", address: file.path, drawer: .bottom),
            ControlArgs(dir: .down, name: "notes", address: file.path, outliveParent: true),
        ] {
            _ = try await send(.pageOpen, args, from: agent, in: c).get()
        }
        await waitUntil("the stored layout to name every page's parent", timeout: Self.serverTimeout) {
            let terminals = try await self.storedLayout()?.workspaces.flatMap(\.tabs).flatMap(\.terminals)
            return terminals?.compactMap(\.page?.parent) == [persistent, persistent, persistent]
        }

        c.window.performClose(nil)
        #expect(!delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        let relaunched = try await firstWindow(of: delegate, "the relaunched window")
        await waitUntil("the agent's pane to reattach", timeout: Self.serverTimeout) {
            relaunched.agentPane(atOrAbove: agent) == agent
        }

        let listed = listedPages(relaunched)
        #expect(Set(listed.keys) == ["spec", "draft", "notes"], "the relaunch lost a page")
        #expect(listed.values.allSatisfy { $0.parent == agent && $0.parentAddress == address })
        let spec = try #require(listed["spec"]?.token)
        let draft = try #require(listed["draft"]?.token)
        _ = try await send(.pageRead, ControlArgs(pane: .token(spec)), from: agent, in: relaunched).get()
        let reopen = ControlArgs(name: "draft", address: file.path, drawer: .bottom)
        _ = try await send(.pageOpen, reopen, from: agent, in: relaunched).get()
        #expect(listedPages(relaunched)["draft"]?.token == draft, "the agent's own drawer page was replaced")
        _ = try await send(.paneClose, ControlArgs(pane: .token(draft)), from: agent, in: relaunched).get()
        #expect(Set(listedPages(relaunched).keys) == ["spec", "notes"])

        _ = try await probe.kill(address, caller: nil, byUser: false)

        await waitUntil("the page to close with its parent", timeout: Self.serverTimeout) {
            Set(self.listedPages(relaunched).keys) == ["notes"]
        }
    }
}
