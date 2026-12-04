import AppKit
import ControlProtocol
import ServerKit
import TerminalKit
import XCTest

@testable import ZenTerm

// Panes on their own zen-server session, with its own state and config, never the user's server.
final class ServerTerminalWindowTests: WindowTestCase {
    private static let executable = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Server/zenterm-server")

    private var root: URL!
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
        guard FileManager.default.isExecutableFile(atPath: Self.executable.path) else {
            throw XCTSkip("build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        }
        let tag = UUID().uuidString.prefix(8).lowercased()
        root = URL(fileURLWithPath: "/tmp/zs-\(tag)")
        let state = root.appendingPathComponent("s")
        let config = root.appendingPathComponent("c")
        for folder in [state, config] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        endpoint = ServerEndpoint(
            executable: Self.executable, session: "t\(tag)",
            environment: ["XDG_STATE_HOME": state.path, "XDG_CONFIG_HOME": config.path])
        server = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
        probe = ServerConnection(endpoint: endpoint)
        originalConfig = GeneralConfig.current
        var general = GeneralConfig.builtIn
        general.shell = "/bin/zsh"
        GeneralConfig.setCurrentForTesting(general)
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { GhosttySurface() }
    }

    override func tearDownWithError() throws {
        for c in controllers + delegates.flatMap(\.windowsForTesting) {
            c.paneWaits.pending.forEach { $0.cancel() }
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        delegates = []
        if !viewsSuite.isEmpty { UserDefaults().removePersistentDomain(forName: viewsSuite) }
        TerminalSurfaceFactory.makeOverride = originalOverride
        if let originalConfig { GeneralConfig.setCurrentForTesting(originalConfig) }
        probe?.close()
        if endpoint != nil { stopServer() }
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func stopServer() {
        let process = Process()
        process.executableURL = endpoint.executable
        process.arguments = ["server", "stop"]
        process.environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
            .merging(["HC_SESSION": endpoint.session ?? ""]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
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

    private func launch(_ server: TerminalServer) throws -> AppDelegate {
        if viewsSuite.isEmpty { viewsSuite = "zenterm-server-views-\(UUID().uuidString)" }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: viewsSuite))
        let delegate = AppDelegate(
            windowFrames: WindowFrameMemory(defaults: defaults), layoutViews: LayoutViewMemory(defaults: defaults))
        delegates.append(delegate)
        delegate.terminalServer = server
        delegate.openLaunchWindowsForTesting()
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

    private func liveTerminals(of window: Int) async throws -> [ServerTerminal] {
        try await probe.connect()
        return try await probe.terminals(labels: ["zen.window": String(window)]).filter(\.isLive)
    }

    private func eventually(
        _ what: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line,
        _ condition: () async throws -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !((try? await condition()) ?? false) {
            guard Date() < deadline else {
                XCTFail("timed out waiting for \(what)", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func test_aShellRunsInAServerTerminal_andQuitWouldNotAsk() async throws {
        let c = window()
        await eventually("the pane's terminal") { try await liveTerminals(of: c.windowID).count == 1 }

        let live = try await liveTerminals(of: c.windowID)
        let terminal = try XCTUnwrap(live.first)
        XCTAssertEqual(terminal.argv.first, "/bin/zsh")
        XCTAssertEqual(terminal.labels["zen.workspace"], "1")
        XCTAssertEqual(terminal.labels["zen.tab"], "1")
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's output on screen") {
            !(surface.activeScreenText ?? "").allSatisfy(\.isWhitespace)
        }
        XCTAssertFalse(c.holdsSessions(outside: server), "quit would ask about a pane it keeps running")
        XCTAssertTrue(c.holdsSessions(outside: nil), "with persistence off, quit asks as it always has")
    }

    func test_outputFromBeforeTheAttachReachesTheScrollback() async throws {
        var general = GeneralConfig.current
        general.shell = "/bin/sh"
        general.shellArgs = ["-c", "seq 1 300; printf 'zen-%s\\n' started; exec sleep 100"]
        GeneralConfig.setCurrentForTesting(general)
        let c = window()
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the program's last line") { surface.text(lastLines: 400)?.contains("zen-started") == true }

        let lines = (surface.text(lastLines: 400) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertTrue(lines.contains("1"), "the first lines never reached the scrollback")
    }

    func test_closingATabEndsItsTerminal() async throws {
        let c = window()
        c.newTabForTesting()
        await eventually("both tabs' terminals") { try await liveTerminals(of: c.windowID).count == 2 }

        c.closeTabForTesting(index: 1)

        await eventually("the closed tab's terminal to end") {
            try await liveTerminals(of: c.windowID).map { $0.labels["zen.tab"] } == ["1"]
        }
    }

    func test_closingTheWindowEndsItsTerminals() async throws {
        let c = window()
        await eventually("the pane's terminal") { try await liveTerminals(of: c.windowID).count == 1 }

        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controllers = []

        await eventually("the window's terminal to end") { try await liveTerminals(of: c.windowID).isEmpty }
    }

    func test_quitLeavesTheTerminalRunning_andTheSessionSweepNeverReachesIt() async throws {
        let delegate = AppDelegate()
        delegate.terminalServer = server
        delegate.addWindowForTesting()
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        await eventually("the pane's terminal") { try await liveTerminals(of: c.windowID).count == 1 }
        let started = try await liveTerminals(of: c.windowID)
        let pid = try XCTUnwrap(started.first?.pid)

        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
        try await Task.sleep(nanoseconds: UInt64((ShellSessionReaper.quitSweepBudget + 0.5) * 1_000_000_000))

        let kept = try await liveTerminals(of: c.windowID)
        XCTAssertEqual(kept.map(\.pid), [pid], "quit ended the terminal")
        XCTAssertEqual(kill(pid_t(pid), 0), 0, "the terminal's shell is gone")
    }

    func test_quitWritesTheLayoutDocumentBeforeTheWindowsTearDown() async throws {
        let delegate = try launch(server)
        await eventually("the launch window") { !delegate.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        c.newTabForTesting()
        await eventually("both tabs' terminals") { try await liveTerminals(of: c.windowID).count == 2 }
        await eventually("the app to know both terminals' addresses") {
            c.layout(address: { self.server.address(of: $0) }).first?.tabs.allSatisfy {
                guard case .leaf(let pane) = $0.panes else { return false }
                return pane.terminal != nil
            } == true
        }

        await quit(delegate)

        let layoutStored = try await storedLayout()

        let layout = try XCTUnwrap(layoutStored)
        XCTAssertEqual(layout.workspaces.count, 1)
        let workspace = try XCTUnwrap(layout.workspaces.first, "quit wrote the layout after the teardown")
        let addresses = workspace.tabs.compactMap {
            guard case .leaf(let pane) = $0.panes else { return nil as String? }
            return pane.terminal
        }
        let live = try await liveTerminals(of: c.windowID).map(\.address)
        XCTAssertEqual(Set(addresses), Set(live), "the document does not name the tabs' terminals")
    }

    func test_aProgramInAServerPaneReadsAsThatProgram_andThePromptAsTheShell() async throws {
        let c = window()
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's foreground") {
            surface.foregroundProcessGroupID.map { ForegroundGroup.isShell($0) } ?? false
        }
        XCTAssertNil(PaneCanvasController.runningProgram(in: surface), "the shell at its prompt read as a program")

        surface.paste("sleep 100")
        surface.submit()

        await eventually("sleep in the foreground") { PaneCanvasController.runningProgram(in: surface) == "sleep" }
    }

    func test_aTerminalAddressArrivingLaterSignalsALayoutChange() async throws {
        var changes = 0
        server.onAddressesChanged = { changes += 1 }
        let c = window()

        await eventually("the pane's terminal address") {
            c.anyTerminalSurface.flatMap { self.server.address(of: $0) } != nil
        }

        XCTAssertGreaterThan(changes, 0, "the address arrived without a signal")
    }

    func test_aRelaunchRestoresTheLayoutQuitSaved_andItsFirstWriteKeepsIt() async throws {
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        c.handle(.splitVertical)
        c.newTabForTesting()
        await eventually("three terminals") { try await liveTerminals(of: c.windowID).count == 3 }
        await quit(first)
        let savedStored = try await storedLayout()
        let saved = try XCTUnwrap(savedStored)

        let relaunched = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
        let second = try launch(relaunched)
        await eventually("the restored window") { !second.windowsForTesting.isEmpty }
        let restored = try XCTUnwrap(second.windowsForTesting.first)

        XCTAssertEqual(second.windowsForTesting.count, 1)
        let workspace = try XCTUnwrap(restored.layout(address: { _ in nil }).first)
        XCTAssertEqual(workspace.key, saved.workspaces.first?.key)
        XCTAssertEqual(workspace.tabs.count, 2)
        guard case .split = workspace.tabs[0].panes else { return XCTFail("the split did not come back") }
        let view = try XCTUnwrap(restored.layoutView().workspaces.first)
        XCTAssertEqual(view.activeTab, 1, "the active tab did not come back")
        XCTAssertEqual(view.tabs.first?.focusedPane, 1, "the split's focused pane did not come back")
        await eventually("the restored panes' terminals") {
            try await liveTerminals(of: restored.windowID).count == 3
        }
        await eventually("the relaunch's own write") {
            let stored = try await storedLayout()
            let addresses = stored?.workspaces.first?.tabs.compactMap { tab -> String? in
                guard case .leaf(let pane) = tab.panes else { return nil }
                return pane.terminal
            }
            let live = try await liveTerminals(of: restored.windowID).map(\.address)
            return addresses?.allSatisfy(live.contains) == true && addresses?.isEmpty == false
        }
        let rewrittenStored = try await storedLayout()
        let rewritten = try XCTUnwrap(rewrittenStored)
        XCTAssertEqual(
            rewritten.workspaces.map(\.key), saved.workspaces.map(\.key), "the relaunch overwrote the layout")
        XCTAssertEqual(rewritten.workspaces.first?.tabs.count, 2)
    }

    private func shellAtPrompt() async throws -> (window: WindowController, surface: TerminalSurface, token: Int) {
        let c = window()
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's prompt") {
            (surface.foregroundProcessGroupID.map { ForegroundGroup.isShell($0) } ?? false)
                && !(surface.activeScreenText ?? "").allSatisfy(\.isWhitespace)
        }
        let token = try XCTUnwrap(c.listing().workspaces.first?.tabs.first?.panes.first?.token)
        return (c, surface, token)
    }

    private func waitResult(
        of request: ControlRequest, in c: WindowController, after act: () -> Void = {}
    ) async throws -> WaitResult {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }, paneWaits: c.paneWaits).respond(to: request) {
            reply = $0
        }
        act()
        await eventually("the wait to answer", timeout: 8) { reply != nil }
        return try XCTUnwrap(try XCTUnwrap(reply).get() as? WaitResult)
    }

    func test_aWaitOnAJobShorterThanTheForegroundPollAnswersItsExit() async throws {
        let (c, surface, token) = try await shellAtPrompt()

        let result = try await waitResult(
            of: ControlRequest(id: 1, cmd: .paneWait, args: ControlArgs(pane: .token(token), timeout: 5)), in: c
        ) {
            surface.paste("(exit 3)")
            surface.submit()
        }

        XCTAssertEqual(result.reason, .exited)
        XCTAssertEqual(result.exitCode, 3)
    }

    func test_aRunWaitOnAShortCommandAnswersItsExit() async throws {
        let (c, _, caller) = try await shellAtPrompt()

        let result = try await waitResult(
            of: ControlRequest(
                id: 1, cmd: .paneRun, args: ControlArgs(cmd: "exit 3", timeout: 5, wait: true),
                caller: ControlCaller(pane: caller, cwd: FileManager.default.temporaryDirectory.path)),
            in: c)

        XCTAssertEqual(result.reason, .exited)
        XCTAssertEqual(result.exitCode, 3)
    }
}
