import AppKit
import ControlProtocol
import ServerKit
import ServerTestSupport
import XCTest

@testable import TerminalKit
@testable import ZenTerm

// Panes on their own zen-server session, with its own state and config, never the user's server.
final class ServerTerminalWindowTests: WindowTestCase {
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
        await eventually("the app to know every pane's address") {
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
        await eventually("the pane's terminal") { try await liveTerminals(of: c).count == 1 }

        let live = try await liveTerminals(of: c)
        let terminal = try XCTUnwrap(live.first)
        XCTAssertEqual(terminal.argv.first, GeneralConfig.current.shell)
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        XCTAssertEqual(terminal.labels[ServerLabel.workspace], workspaceKeys(c).first)
        XCTAssertEqual(terminal.labels[ServerLabel.tab], tab.key.uuidString)
        XCTAssertEqual(terminal.labels[ServerLabel.pane], tab.paneHandles.first.map { String($0.token) })
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's output on screen") {
            !(surface.activeScreenText ?? "").allSatisfy(\.isWhitespace)
        }
        XCTAssertFalse(c.quitWouldStopWork(outside: server), "quit would ask about a pane it keeps running")
    }

    func test_aBuildWhoseWorktreeIsGone_countsItsServerPanesAsWorkOnQuit() async throws {
        let c = window()
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's foreground") {
            surface.foregroundProcessGroupID.map { ForegroundGroup.isShell($0) } ?? false
        }
        surface.paste("sleep 100")
        surface.submit()
        await eventually("sleep in the foreground") { surface.isBusy }
        let worktree = root.scratch.appendingPathComponent("wt")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        let session = WorktreeServerSessions.session(of: build)
        func kept(isOnlyInstance: Bool = true) -> TerminalServer? {
            WorktreeServerSessions.serverKeptByQuit(
                server, build: build, bundleURL: build.deletingLastPathComponent(), session: session,
                isOnlyInstance: isOnlyInstance)
        }

        XCTAssertFalse(c.quitWouldStopWork(outside: kept()), "quit asked about a pane its worktree's session keeps")
        try FileManager.default.removeItem(at: worktree)
        XCTAssertTrue(c.quitWouldStopWork(outside: kept()), "quit would end a busy server pane without asking")
        XCTAssertFalse(
            c.quitWouldStopWork(outside: kept(isOnlyInstance: false)),
            "quit counted a pane whose session another instance of the build keeps")
    }

    func test_aPromptDrawnBeforeThePaneFirstResizes_staysOnScreen() async throws {
        var general = GeneralConfig.current
        general.shell = "/bin/sh"
        let prompt = "printf '\\r\\033]133;A\\007zen-prompt \\033]133;B\\007'"
        general.shellArgs = ["-c", "trap \"\(prompt)\" WINCH; \(prompt); while :; do sleep 1 & wait; done"]
        GeneralConfig.setCurrentForTesting(general)
        let c = window()
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the prompt") { surface.activeScreenText?.contains("zen-prompt") == true }
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(
            surface.activeScreenText?.contains("zen-prompt") == true, "the pane's own resize cleared the prompt")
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
        await eventually("both tabs' terminals") { try await liveTerminals(of: c).count == 2 }

        let kept = c.controllerForTesting(tab: try XCTUnwrap(c.tabOrderForTesting.first))?.key.uuidString

        c.closeTabForTesting(index: 1)

        await eventually("the closed tab's terminal to end") {
            try await liveTerminals(of: c).map { $0.labels[ServerLabel.tab] } == [kept]
        }
    }

    func test_closingTheWindowEndsItsTerminals() async throws {
        let c = window()
        await eventually("the pane's terminal") { try await liveTerminals(of: c).count == 1 }
        let keys = workspaceKeys(c)

        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controllers = []

        await eventually("the window's terminal to end") { try await liveTerminals(in: keys).isEmpty }
    }

    func test_quitLeavesTheTerminalRunning_andTheSessionSweepNeverReachesIt() async throws {
        let delegate = AppDelegate()
        delegate.terminalServer = server
        delegate.addWindowForTesting()
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        await eventually("the pane's spawned terminal") { try await liveTerminals(of: c).first?.pid != nil }
        let started = try await liveTerminals(of: c)
        let pid = try XCTUnwrap(started.first?.pid)
        let keys = workspaceKeys(c)

        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
        try await Task.sleep(nanoseconds: UInt64((ShellSessionReaper.quitSweepBudget + 0.5) * 1_000_000_000))

        let kept = try await liveTerminals(in: keys)
        XCTAssertEqual(kept.map(\.pid), [pid], "quit ended the terminal")
        XCTAssertEqual(kill(pid_t(pid), 0), 0, "the terminal's shell is gone")
    }

    func test_quitWritesTheLayoutDocumentBeforeTheWindowsTearDown() async throws {
        let delegate = try launch(server)
        await eventually("the launch window") { !delegate.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        c.newTabForTesting()
        await eventually("both tabs' terminals") { try await liveTerminals(of: c).count == 2 }
        await eventually("the app to know both terminals' addresses") {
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
        await eventually("three terminals") { try await liveTerminals(of: c).count == 3 }
        await awaitAddresses(c)
        await quit(first)
        let savedStored = try await storedLayout()
        let saved = try XCTUnwrap(savedStored)

        let relaunched = root.terminalServer()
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
            try await liveTerminals(of: restored).count == 3
        }
        await eventually("the relaunch's own write") {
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
        await eventually("the restored window") { !delegate.windowsForTesting.isEmpty }
        return (delegate, try XCTUnwrap(delegate.windowsForTesting.first))
    }

    private func firstPane(of c: WindowController) throws -> PaneHandle {
        let tab = try XCTUnwrap(c.controllerForTesting(tab: XCTUnwrap(c.tabOrderForTesting.first)))
        return try XCTUnwrap(tab.paneHandles.first)
    }

    private func useShell(_ shell: String, _ args: [String] = []) {
        var general = GeneralConfig.current
        general.shell = shell
        general.shellArgs = args
        GeneralConfig.setCurrentForTesting(general)
    }

    private func promptRows(_ surface: TerminalSurface) -> Int {
        guard let grid = surface.grid else { return 0 }
        return (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    private func rowTexts(_ surface: TerminalSurface, where include: (TerminalGridRow) -> Bool = { _ in true })
        -> [String]
    {
        guard let grid = surface.grid else { return [] }
        return (0..<grid.rowCount).compactMap { index in
            guard let row = grid.row(index), include(row), !row.cells.isEmpty else { return nil }
            let end = TerminalGridPoint(row: index, column: row.cells.count - 1)
            return grid.text(from: TerminalGridPoint(row: index, column: 0), to: end)
        }
    }

    // Wider than a surface's provisional grid, narrower than the test window's.
    private static let wideText = "zen-" + String(repeating: "0123456789", count: 5) + "abcdef"

    func test_aRelaunchReattachesThePane_withItsScreenScrollbackModesAndToken() async throws {
        useShell("/bin/sh", ["-c", "seq 1 300; printf 'zen-%s\\n' ready; printf '\\033[?2004h'; exec cat -v"])
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the program's ready line") { surface.text(lastLines: 400)?.contains("zen-ready") == true }
        let startedFound = try await liveTerminals(of: c)
        let started = try XCTUnwrap(startedFound.first)
        let token = try firstPane(of: c).token
        await awaitAddresses(c)
        await quit(first)

        let (_, restored) = try await relaunch()
        let shown = try XCTUnwrap(restored.anyTerminalSurface)
        await eventually("the reattached screen") { shown.text(lastLines: 400)?.contains("zen-ready") == true }

        let live = try await liveTerminals(of: restored)
        XCTAssertEqual(live.map(\.address), [started.address], "the pane did not reattach to its terminal")
        XCTAssertEqual(live.map(\.pid), [started.pid])
        let lines = (shown.text(lastLines: 400) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertTrue(lines.contains("1"), "the scrollback did not come back")
        shown.paste("pasted")
        await eventually("a bracketed paste") { shown.text(lastLines: 5)?.contains("[200~pasted") == true }
        XCTAssertEqual(try firstPane(of: restored).token, token, "the pane's token changed")
        restored.newTabForTesting()
        let tokens = try XCTUnwrap(restored.controllerForTesting(tab: XCTUnwrap(restored.tabOrderForTesting.last)))
            .paneHandles.map(\.token)
        XCTAssertTrue(tokens.allSatisfy { $0 > token }, "a new pane took a token at or below a restored one")
    }

    func test_aLineWiderThanANewSurface_isStillOneRowAfterARelaunch() async throws {
        useShell("/bin/sh", ["-c", "printf '%s\\n' \(Self.wideText); exec cat"])
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the wide line") { surface.text(lastLines: 40)?.contains("zen-0123") == true }
        XCTAssertTrue(
            rowTexts(surface).contains { $0.contains(Self.wideText) }, "the wide line was split before the relaunch")
        await awaitAddresses(c)
        await quit(first)

        let (_, restored) = try await relaunch()
        let shown = try XCTUnwrap(restored.anyTerminalSurface)
        await eventually("the reattached screen") { shown.text(lastLines: 40)?.contains("zen-0123") == true }

        XCTAssertTrue(
            rowTexts(shown).contains { $0.contains(Self.wideText) },
            "the relaunch split the wide line: \(rowTexts(shown))")
    }

    func test_aLineWiderThanItsPane_staysOneLineAfterARelaunch_besideARightPrompt() async throws {
        let long = "zen-" + String(repeating: "0123456789", count: 40)
        try Data("PS1='%# '\nRPROMPT='right'\n".utf8).write(to: zshConfig.appendingPathComponent(".zshrc"))
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's prompt") { self.promptRows(surface) >= 1 && !surface.isBusy }
        surface.paste("printf '%s\\n' \(long)")
        surface.submit()
        await eventually("the long line") { surface.text(lastLines: 40)?.contains(long) == true }
        await eventually("the next prompt") { self.promptRows(surface) >= 2 && !surface.isBusy }
        XCTAssertTrue(lines(surface).contains(long), "the long line was split before the relaunch")
        await awaitAddresses(c)
        await quit(first)

        let (_, restored) = try await relaunch()
        let shown = try XCTUnwrap(restored.anyTerminalSurface)
        await eventually("the reattached long line") { self.lines(shown).contains(long) }

        XCTAssertTrue(lines(shown).contains(long), "the relaunch hard-wrapped the long line: \(lines(shown))")
    }

    private func lines(_ surface: TerminalSurface) -> [String] {
        (surface.text(lastLines: 40) ?? "").split(separator: "\n").map(String.init)
    }

    func test_aShellAtItsPromptReattaches_withItsPromptRowsMarked_andReadsIdle() async throws {
        try Data("PS1='\(Self.wideText) %# '\n".utf8).write(to: zshConfig.appendingPathComponent(".zshrc"))
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's prompt") { self.promptRows(surface) >= 1 && !surface.isBusy }
        surface.submit()
        await eventually("a second prompt") { self.promptRows(surface) >= 2 && !surface.isBusy }
        let livePrompts = promptRows(surface)
        XCTAssertTrue(
            rowTexts(surface) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "a prompt was split before the relaunch")
        let startedFound = try await liveTerminals(of: c)
        let started = try XCTUnwrap(startedFound.first)
        await awaitAddresses(c)
        await quit(first)

        let (_, restored) = try await relaunch()
        let shown = try XCTUnwrap(restored.anyTerminalSurface)
        await eventually("the reattached prompts") { self.promptRows(shown) >= livePrompts }

        XCTAssertEqual(promptRows(shown), livePrompts, "the reattached screen lost its prompt rows")
        XCTAssertTrue(
            rowTexts(shown) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "the relaunch split a prompt: \(rowTexts(shown))")
        XCTAssertFalse(shown.isBusy, "a shell at its prompt reads busy after a reattach")
        let live = try await liveTerminals(of: restored)
        XCTAssertEqual(live.map(\.address), [started.address])
    }

    func test_aPaneWhoseTerminalIsGone_startsAFreshShellInItsSavedFolder_withAFreshToken() async throws {
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await eventually("the pane's terminal") { try await liveTerminals(of: c).count == 1 }
        let goneFound = try await liveTerminals(of: c)
        let gone = try XCTUnwrap(goneFound.first)
        let token = try firstPane(of: c).token
        let keys = workspaceKeys(c)
        await awaitAddresses(c)
        await quit(first)
        try await probe.connect()
        _ = try await probe.kill(gone.address)
        await eventually("the killed terminal to end") { try await liveTerminals(in: keys).isEmpty }

        let (_, restored) = try await relaunch()
        await eventually("a fresh terminal") { try await liveTerminals(of: restored).count == 1 }

        let freshFound = try await liveTerminals(of: restored)
        let fresh = try XCTUnwrap(freshFound.first)
        XCTAssertNotEqual(fresh.address, gone.address)
        XCTAssertEqual(fresh.cwd, gone.cwd, "the fresh shell did not start in the saved folder")
        XCTAssertGreaterThan(try firstPane(of: restored).token, token, "the fresh shell reused the gone shell's token")
    }

    func test_aPaneTerminalNoPaneNames_opensAsAFloatInItsTab_orInANewTab_andAScratchWithNoTabEnds() async throws {
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await eventually("the pane's terminal") { try await liveTerminals(of: c).count == 1 }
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
        await eventually("both terminals placed") { restored.tabOrderForTesting.count == 2 }

        let tabs = try restored.tabOrderForTesting.map { try XCTUnwrap(restored.controllerForTesting(tab: $0)) }
        XCTAssertEqual(tabs.first?.key, tab)
        let float = try XCTUnwrap(tabs.first?.paneHandles.first { $0.location == .float })
        XCTAssertEqual(float.token, token, "the float did not keep the terminal's token")
        await eventually("the layout to name both terminals") {
            let named = try await self.storedLayout()?.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }
                .compactMap(\.terminal)
            return named.map { Set([labeled.address, unlabeled.address]).isSubset(of: $0) } == true
        }
        await eventually("the scratch terminal to end") { try await !self.probe.terminal(scratch.address).isLive }
    }

    private func launchedWindow(_ launched: AppDelegate? = nil) async throws -> (AppDelegate, WindowController) {
        let delegate = try launched ?? launch(server)
        await eventually("the launch window") { !delegate.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        await eventually("the pane's terminal") { try await self.liveTerminals(of: c).count == 1 }
        await eventually("the launch to finish restoring") { delegate.isRecordingLayoutForTesting }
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

        await eventually("the terminal as a float in its tab") {
            tab.paneHandles.contains { $0.location == .float && $0.token == token }
        }
        await eventually("the float showing the terminal") { self.server.isShowing(started.address) }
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

        await eventually("both terminals as tabs in Recovered") { self.recoveredTabs(in: c).count == 2 }
        XCTAssertEqual(c.workspaceIDsForTesting.count, 2, "each terminal got a workspace of its own")
        XCTAssertEqual(c.activeWorkspaceIDForTesting, home, "a placed terminal took the screen")
        await eventually("both terminals showing") {
            self.server.isShowing(first.address) && self.server.isShowing(second.address)
        }
        await eventually("both panes to read busy") {
            self.recoveredTabs(in: c).allSatisfy { $0.allSurfaces.contains(where: \.isBusy) }
        }

        c.requestCloseWorkspace(id: try XCTUnwrap(recoveredWorkspace(in: c)))
        XCTAssertTrue(c.isConfirmOpen, "closing Recovered with running terminals did not ask")
        try confirmClose(in: c)

        await eventually("both terminals to end") {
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

        await eventually("the terminal as a second tab in Inner") {
            c.tabIDsForTesting(workspace: innerID).count == 2 && self.server.isShowing(started.address)
        }
        XCTAssertNil(recoveredWorkspace(in: c), "a terminal inside a configured workspace went to Recovered")
        XCTAssertEqual(c.workspaceIDsForTesting.map { c.tabIDsForTesting(workspace: $0).count }, [1, 1, 2])
    }

    func test_aTerminalStillEndingAfterItsPaneClosed_isNotPlacedAgain() async throws {
        let (_, c) = try await launchedWindow()
        let stubborn = try await startSleeper(["/bin/sh", "-c", "trap '' HUP TERM; exec /bin/sleep 300"])
        await eventually("the terminal in Recovered") { self.server.isShowing(stubborn.address) }
        let tab = try XCTUnwrap(recoveredWorkspace(in: c).flatMap { c.tabIDsForTesting(workspace: $0).first })

        c.closeTabForTesting(tab: tab)
        XCTAssertTrue(server.isWithheld(stubborn.address), "precondition: the terminal outlives its pane's close")
        let next = try await startSleeper()

        await eventually("the next terminal in Recovered") { self.server.isShowing(next.address) }
        XCTAssertFalse(server.isShowing(stubborn.address), "a terminal the app is ending came back as a tab")
        XCTAssertEqual(recoveredTabs(in: c).count, 1)
        await eventually("the closed terminal to end") { try await !self.probe.terminal(stubborn.address).isLive }
    }

    func test_aTerminalThatEndedBeforeItsAdoptionAttached_leavesNoShellBehind() async throws {
        let delegate = try launch(server)
        let (_, c) = try await launchedWindow(delegate)
        let gone = LiveTerminal(address: "t999999", cwd: root.scratch.path, labels: [:])

        delegate.restoreLayoutForTesting(load: { nil }, live: { [gone] }, budget: 5)

        await eventually("the listed terminal placed, then its tab closed") {
            delegate.windowsForTesting.count == 2
                && delegate.windowsForTesting.allSatisfy { self.recoveredWorkspace(in: $0) == nil }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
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
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertFalse(server.isShowing(theirs.address), "another instance's terminal opened as a tab here")
        XCTAssertNil(recoveredWorkspace(in: c))

        other = nil
        let later = try await startSleeper()
        await eventually("both terminals placed once this is the only instance") {
            self.server.isShowing(theirs.address) && self.server.isShowing(later.address)
        }
    }

    func test_anUnlabeledTerminalFoundAtLaunch_opensInRecovered_andTheNextLaunchAddsToThatWorkspace() async throws {
        let (first, _) = try await launchedWindow()
        await quit(first)
        let early = try await startSleeper()

        let (second, restored) = try await relaunch()
        await eventually("the terminal in Recovered") { self.recoveredTabs(in: restored).count == 1 }
        await eventually("the layout to name the terminal") {
            let named = try await self.storedLayout()?.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }
            return named?.compactMap(\.terminal).contains(early.address) == true
        }
        await quit(second)
        let late = try await startSleeper()

        let (third, again) = try await relaunch()
        await eventually("both terminals in Recovered") { self.recoveredTabs(in: again).count == 2 }
        XCTAssertEqual(again.workspaceNamesForTesting.filter { $0 == "Recovered" }.count, 1)
        await eventually("both terminals showing") {
            let surfaces = self.recoveredTabs(in: again).flatMap(\.allSurfaces)
            return Set(surfaces.compactMap { third.terminalServer?.address(of: $0) }) == [early.address, late.address]
        }
    }

    private func relaunchWithAScratchCommandRunning() async throws -> (AppDelegate, WindowController, String) {
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let surface = try XCTUnwrap(c.floatsForTesting.shownSurface)
        await eventually("the Scratch shell's prompt") { self.promptRows(surface) >= 1 && !surface.isBusy }
        surface.paste("echo zen-$((6 * 7)); sleep 300")
        surface.submit()
        await eventually("the Scratch command's output") { surface.text(lastLines: 20)?.contains("zen-42") == true }
        await eventually("the Scratch terminal's address") { self.server.address(of: surface) != nil }
        let address = try XCTUnwrap(server.address(of: surface))
        await awaitAddresses(c)
        await quit(first)
        try await probe.connect()
        let resizing = try await probe.attach(address, columns: 120, rows: 40) { _ in }
        await eventually("the Scratch terminal at another size") {
            try await self.probe.terminal(address).columns == 120
        }
        resizing.detach()

        let (second, restored) = try await relaunch()
        await eventually("the adopted Scratch") { restored.dockForTesting.scratchActivityForTesting }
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
        await eventually("the hidden Scratch's attached screen") {
            hidden.text(lastLines: 20)?.contains("zen-42") == true
        }
        let hiddenSize = [hidden.cellMetrics?.columns, hidden.cellMetrics?.rows]
        await eventually("the server to hold the hidden Scratch's size") {
            let terminal = try await self.probe.terminal(address)
            return [terminal.columns, terminal.rows] == hiddenSize
        }

        restored.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let shown = try XCTUnwrap(floats.shownSurface)
        XCTAssertTrue(shown === hidden, "Scratch started a fresh shell")
        await eventually("the reattached Scratch screen") { shown.text(lastLines: 20)?.contains("zen-42") == true }
        restored.window.contentView?.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(shown.view as? GhosttyHostView)
        await eventually("the shown Scratch to push its card's frame") {
            host.bounds.size != .zero && host.lastPushedFrameForTesting == host.bounds.size
        }

        XCTAssertEqual(
            [shown.cellMetrics?.columns, shown.cellMetrics?.rows], hiddenSize,
            "the hidden Scratch held a size other than its card's")
    }

    func test_closingTheTabOfABusyAdoptedScratchWarns() async throws {
        let (_, restored, _) = try await relaunchWithAScratchCommandRunning()
        let kept = try XCTUnwrap(restored.tabOrderForTesting.first)
        await eventually("the adopted Scratch to read busy") {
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

        await eventually("the adopted Scratch terminal to end") { try await !self.probe.terminal(address).isLive }
    }

    // Terminating a surface reads `NSApp`, which no window has made yet in this test.
    func test_aSurfaceClosedBeforeItsReattachLands_endsItsTerminal() async throws {
        _ = NSApplication.shared
        try await probe.connect()
        let running = try await probe.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: [:]))
        let surface = GhosttySurface()

        server.reattach(surface, to: running.address, ShellLaunch.shell(cwd: nil), labels: [:])
        surface.terminate()

        await eventually("the closed surface's terminal to end") {
            try await !self.probe.terminal(running.address).isLive
        }
    }

    func test_aSurfaceClosedWhileTheServerLinkIsDown_endsItsTerminalOnceTheLinkReturns() async throws {
        _ = NSApplication.shared
        try await probe.connect()
        let running = try await probe.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: [:]))
        let surface = GhosttySurface()
        server.reattach(surface, to: running.address, ShellLaunch.shell(cwd: nil), labels: [:])
        await eventually("the surface to show the terminal") { surface.isStarted }

        let restart = Task { try await root.hc(["server", "restart"]) }
        await eventually("the server link to drop", timeout: 30) {
            do {
                _ = try await self.probe.terminal(running.address)
                return false
            } catch ServerError.disconnected {
                return true
            }
        }
        surface.terminate()
        let status = try await restart.value
        XCTAssertEqual(status, 0)

        await eventually("the closed surface's terminal to end", timeout: 30) {
            try await !self.probe.terminal(running.address).isLive
        }
    }

    func test_aSecondInstanceOfTheFlavor_startsItsOwnShells_andLeavesTheFirstOnesTerminalsAndLayoutAlone()
        async throws
    {
        let first = try launch(server)
        await eventually("the launch window") { !first.windowsForTesting.isEmpty }
        let c = try XCTUnwrap(first.windowsForTesting.first)
        await eventually("the pane's terminal") { try await liveTerminals(of: c).count == 1 }
        await eventually("the layout to name it") {
            try await self.storedLayout()?.workspaces.first?.tabs.first?.terminals.first?.terminal != nil
        }
        let shownFound = try await liveTerminals(of: c)
        let shown = try XCTUnwrap(shownFound.first)

        let second = root.terminalServer()
        let other = try launch(second, ownsServerTerminals: false)
        await eventually("the second instance's window") { !other.windowsForTesting.isEmpty }
        let opened = try XCTUnwrap(other.windowsForTesting.first)
        await eventually("its own terminal") { try await liveTerminals(of: opened).count == 1 }

        let surface = try XCTUnwrap(opened.anyTerminalSurface)
        XCTAssertNotEqual(
            second.address(of: surface), shown.address, "the second instance took the first one's terminal")
        XCTAssertFalse(second.isShowing(shown.address))
        XCTAssertEqual(other.windowsForTesting.count, 1)
        XCTAssertFalse(other.isRecordingLayoutForTesting, "the second instance records over the first one's layout")
        let stored = try await storedLayout()?.workspaces.flatMap(\.tabs).flatMap(\.terminals).map(\.terminal)
        XCTAssertEqual(stored, [shown.address])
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
        ControlResponder(
            windows: { [c] }, keyWindow: { c }, paneWaits: c.paneWaits, launchedPaneExits: c.launchedPaneExits
        ).respond(to: request) {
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
                id: 1, cmd: .paneRun, args: ControlArgs(cmd: "echo zen-short; exit 3", timeout: 5, wait: true),
                caller: ControlCaller(pane: caller, cwd: FileManager.default.temporaryDirectory.path)),
            in: c)

        XCTAssertEqual(result.reason, .exited)
        XCTAssertEqual(result.exitCode, 3)
        XCTAssertTrue(
            result.text?.contains("zen-short") == true, "the short job's output was lost: \(result.text ?? "nil")")
    }

    func test_aRunWaitOnAJobASignalEnds_neverAnswersExitZero() async throws {
        let (c, _, caller) = try await shellAtPrompt()

        let result = try await waitResult(
            of: ControlRequest(
                id: 1, cmd: .paneRun, args: ControlArgs(cmd: "kill -9 $$", timeout: 5, wait: true),
                caller: ControlCaller(pane: caller, cwd: FileManager.default.temporaryDirectory.path)),
            in: c)

        XCTAssertEqual(result.reason, .exited)
        XCTAssertNil(result.exitCode, "a job a signal ended answered exit \(result.exitCode.map(String.init) ?? "nil")")
    }

    private func copies(of line: String, in surface: TerminalSurface) -> Int {
        (surface.text(lastLines: 5000) ?? "").split(separator: "\n").filter {
            $0.trimmingCharacters(in: .whitespaces) == line
        }.count
    }

    private func echo(_ word: String, in surface: TerminalSurface) async {
        surface.paste("echo \(word)")
        surface.submit()
        await eventually("\(word) and the prompt after it", timeout: 30) {
            self.copies(of: word, in: surface) >= 1 && !surface.isBusy
        }
    }

    func test_twoRelaunchesAtAPrompt_leaveOneCopyOfThePanesHistory_andItsPromptMarks() async throws {
        try Data("PS1='\(Self.wideText) %# '\n".utf8).write(to: zshConfig.appendingPathComponent(".zshrc"))
        var delegate = try launch(server)
        await eventually("the launch window") { !delegate.windowsForTesting.isEmpty }
        var surface = try XCTUnwrap(delegate.windowsForTesting.first?.anyTerminalSurface)
        await eventually("the shell's prompt") { self.promptRows(surface) >= 1 && !surface.isBusy }
        await echo("zen-history", in: surface)
        XCTAssertTrue(
            surface.grid?.row(0)?.wraps == true, "the prompt and its command fit one row: \(rowTexts(surface))")
        let started = try await liveTerminals(of: XCTUnwrap(delegate.windowsForTesting.first)).map(\.address)

        for _ in 1...2 {
            let owner = try XCTUnwrap(delegate.terminalServer)
            await eventually("the app to know the pane's address") { owner.address(of: surface) != nil }
            await quit(delegate)
            let (relaunched, restored) = try await relaunch()
            delegate = relaunched
            surface = try XCTUnwrap(restored.anyTerminalSurface)
            await eventually("the reattached prompt") { self.promptRows(surface) >= 2 && !surface.isBusy }
            XCTAssertEqual(promptRows(surface), 2, "the relaunch moved a prompt's start: \(rowTexts(surface))")
            let shown = try await liveTerminals(of: restored).map(\.address)
            XCTAssertEqual(shown, started, "the pane did not reattach to its terminal")
        }

        XCTAssertEqual(copies(of: "zen-history", in: surface), 1, surface.text(lastLines: 60) ?? "")
    }

    func test_twoServerRestartsAtAPrompt_leaveOneCopyOfTheScreen() async throws {
        let (_, surface, _) = try await shellAtPrompt()
        await echo("zen-screen", in: surface)

        for round in 1...2 {
            let status = try await root.hc(["server", "restart"])
            XCTAssertEqual(status, 0)
            await echo("zen-restart-\(round)", in: surface)
        }

        XCTAssertEqual(copies(of: "zen-screen", in: surface), 1, surface.text(lastLines: 60) ?? "")
        XCTAssertEqual(copies(of: "zen-restart-1", in: surface), 1, surface.text(lastLines: 60) ?? "")
    }

    func test_closingTheLastWindowWithAProgramRunning_asksNothing_andReopeningReattachesItsTerminal() async throws {
        let delegate = try launch(server)
        await eventually("the launch window") { !delegate.windowsForTesting.isEmpty }
        await eventually("the layout recording") { delegate.isRecordingLayoutForTesting }
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        let surface = try XCTUnwrap(c.anyTerminalSurface)
        await eventually("the shell's foreground") {
            surface.foregroundProcessGroupID.map { ForegroundGroup.isShell($0) } ?? false
        }
        surface.paste("sleep 300")
        surface.submit()
        await eventually("sleep in the foreground") { surface.isBusy }
        await awaitAddresses(c)
        let started = try await liveTerminals(of: c).map(\.address)
        let keys = workspaceKeys(c)

        c.window.performClose(nil)

        XCTAssertFalse(c.isConfirmOpen, "closing the last window asked about a program it keeps running")
        XCTAssertTrue(delegate.windowsForTesting.isEmpty, "the last window stayed open")
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        await eventually("the reopened window") { !delegate.windowsForTesting.isEmpty }
        let reopened = try XCTUnwrap(delegate.windowsForTesting.first)
        XCTAssertEqual(workspaceKeys(reopened), keys, "the reopened window lost the last window's workspace")
        await eventually("the pane to reattach to its terminal") {
            reopened.anyTerminalSurface.flatMap { self.server.address(of: $0) } == started.first
        }
        let shown = try await liveTerminals(of: reopened).map(\.address)
        XCTAssertEqual(shown, started, "the close ended the terminal, so the reopen started a fresh one")
    }
}
