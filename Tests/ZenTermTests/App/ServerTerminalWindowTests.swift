import AppKit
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
        for c in controllers { c.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controllers = []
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
        let delegate = AppDelegate()
        delegate.terminalServer = server
        delegate.addWindowForTesting()
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        c.newTabForTesting()
        for index in [1, 0] {
            c.selectTabForTesting(index: index)
            await eventually("tab \(index + 1)'s terminal address") {
                c.anyTerminalSurface.flatMap { self.server.address(of: $0) } != nil
            }
        }

        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)

        try await probe.connect()
        let stored = try await probe.document(named: LayoutDocument.name)
        let layout = try LayoutDocument.decode(XCTUnwrap(stored.json))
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
}
