import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// A surface in a window attached to a zen-server terminal whose shell got ShellIntegrationLaunch's argv and env.
final class ServerShellIntegrationTests: ServerTestCase {
    private var window: NSWindow?
    private var folder: URL!
    private var surfaces: [GhosttySurface] = []
    private var attachments: [ServerAttachment] = []

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        folder = URL(fileURLWithPath: "/tmp/zsi-\(UUID().uuidString.prefix(6).lowercased())")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "PS1='zen%# '\n".write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        await MainActor.run { detachAll() }
        await MainActor.run {
            window?.close()
            window = nil
        }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        try await super.tearDown()
    }

    @MainActor
    private func mountWindow() -> NSWindow {
        if let window { return window }
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        self.window = window
        return window
    }

    private func runZsh(integrated: Bool) async throws -> ServerTerminal {
        let argv = ["/bin/zsh", "-il"]
        let launch = ShellIntegrationLaunch(
            argv: argv, inherited: ProcessInfo.processInfo.environment.merging(["ZDOTDIR": folder.path]) { $1 })
        XCTAssertEqual(launch.shell, .zsh)
        return try await connection.run(
            TerminalRunRequest(
                argv: integrated ? launch.argv : argv, cwd: folder.path,
                environment: integrated ? launch.environment : ["ZDOTDIR": folder.path],
                labels: ["owner": "zen-777-tests"]))
    }

    @MainActor
    private func attachedSurface(to terminal: ServerTerminal, delegate: TerminalSurfaceDelegate? = nil) async throws
        -> (GhosttySurface, TerminalGrid)
    {
        let window = mountWindow()
        let surface = GhosttySurface()
        surface.delegate = delegate
        surfaces.append(surface)
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        let link = SurfaceLink()
        let feed = surface.startExternal(TerminalSurfaceConfig(), host: link)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let grid = try XCTUnwrap(surface.grid)
        let host = try XCTUnwrap(surface.view as? GhosttyHostView)
        let settled = await waitFor {
            host.lastPushedFrameForTesting == host.bounds.size
                && grid.row(grid.viewportTop)?.cells.count == surface.cellMetrics?.columns
        }
        XCTAssertTrue(settled, "the grid never took the view's size")
        let metrics = try XCTUnwrap(surface.cellMetrics)
        let attachment = try await connection.attach(
            terminal.address, columns: metrics.columns, rows: metrics.rows, history: 200
        ) { event in
            if case .output(let bytes) = event { feed.feed(bytes) }
        }
        link.attachment = attachment
        attachments.append(attachment)
        surface.focus()
        surface.setFocused(true)
        return (surface, grid)
    }

    @MainActor
    private func detachAll() {
        attachments.forEach { $0.detach() }
        attachments = []
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        surfaces = []
    }

    @MainActor
    private func type(_ text: String) {
        attachments.last?.write(Data(text.utf8))
    }

    @MainActor
    private func waitFor(_ timeout: TimeInterval = 20, _ done: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return done()
    }

    @MainActor
    private func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    @MainActor
    private func awaitLine(_ grid: TerminalGrid, _ match: @escaping (String) -> Bool) async -> String? {
        var found: String?
        _ = await waitFor {
            found = self.screen(grid).last(where: match)
            return found != nil
        }
        return found
    }

    @MainActor
    private func promptRows(_ grid: TerminalGrid) -> Int {
        (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    @MainActor
    private func awaitIdlePrompt(_ surface: GhosttySurface, _ grid: TerminalGrid, count: Int = 1) async -> Bool {
        await waitFor { self.promptRows(grid) >= count && !surface.isBusy }
    }

    @MainActor
    private func assertBusyThenIdle(_ surface: GhosttySurface, file: StaticString = #filePath, line: UInt = #line)
        async
    {
        type("sleep 2\r")
        let busy = await waitFor(3) { surface.isBusy }
        XCTAssertTrue(busy, "a running command reads busy", file: file, line: line)
        let idle = await waitFor(10) { !surface.isBusy }
        XCTAssertTrue(idle, "back at the prompt reads idle", file: file, line: line)
    }

    @MainActor
    func test_zshMarksPromptsAndReportsBusyIdleExitCodeFolderAndTitleLive() async throws {
        let terminal = try await runZsh(integrated: true)
        let spy = SurfaceSpy()
        let (surface, grid) = try await attachedSurface(to: terminal, delegate: spy)
        let prompted = await awaitIdlePrompt(surface, grid)
        XCTAssertTrue(prompted, "no OSC 133 prompt: \(screen(grid).filter { !$0.isEmpty })")
        let started = await waitFor(5) { spy.cwds.last?.lastPathComponent == self.folder.lastPathComponent }
        XCTAssertTrue(started, "the starting folder: \(spy.cwds)")

        type("cd sub\r")
        let moved = await waitFor(5) { spy.cwds.last?.lastPathComponent == "sub" }
        XCTAssertTrue(moved, "the folder after cd: \(spy.cwds)")

        await assertBusyThenIdle(surface)
        XCTAssertTrue(spy.titles.contains { $0.contains("sleep 2") }, "the running command's title: \(spy.titles)")
        XCTAssertGreaterThanOrEqual(promptRows(grid), 3)

        type("false\r")
        let failed = await waitFor(5) { spy.finished.last?.exitCode == 1 }
        XCTAssertTrue(failed, "the exit code: \(spy.finished)")
    }

    @MainActor
    func test_zshKeepsPromptsFolderTitleAndBusyAfterAReattach() async throws {
        let terminal = try await runZsh(integrated: true)
        let (first, firstGrid) = try await attachedSurface(to: terminal)
        let prompted = await awaitIdlePrompt(first, firstGrid)
        XCTAssertTrue(prompted)
        type("cd sub\r")
        let echoed = await awaitIdlePrompt(first, firstGrid, count: 2)
        XCTAssertTrue(echoed)
        let livePrompts = promptRows(firstGrid)
        detachAll()

        let spy = SurfaceSpy()
        let (surface, grid) = try await attachedSurface(to: terminal, delegate: spy)
        let restored = await waitFor(10) { self.promptRows(grid) == livePrompts && spy.cwds.last != nil }
        XCTAssertTrue(restored, "prompt rows \(promptRows(grid)) of \(livePrompts), folders \(spy.cwds)")
        XCTAssertEqual(spy.cwds.last?.lastPathComponent, "sub", "the folder survives the reattach")
        XCTAssertFalse(spy.titles.isEmpty, "the title survives the reattach")
        XCTAssertFalse(surface.isBusy, "an idle shell reads idle right after a reattach")

        await assertBusyThenIdle(surface)
        type("false\r")
        let failed = await waitFor(5) { spy.finished.last?.exitCode == 1 }
        XCTAssertTrue(failed, "the exit code after a reattach: \(spy.finished)")
    }

    @MainActor
    func test_zshWithoutTheIntegrationMarksNoPromptAndReadsBusy() async throws {
        let terminal = try await runZsh(integrated: false)
        let (surface, grid) = try await attachedSurface(to: terminal)
        let line = await awaitLine(grid) { $0.hasPrefix("zen%") }
        XCTAssertNotNil(line, "the shell never prompted: \(screen(grid).filter { !$0.isEmpty })")
        try? await Task.sleep(nanoseconds: 1_000_000_000)

        XCTAssertEqual(promptRows(grid), 0)
        XCTAssertTrue(surface.isBusy, "a shell with no prompt marks reads busy")
    }

    @MainActor
    func test_aProgramSeesXtermGhosttyAndInfocmpResolvesIt() async throws {
        let script = """
            printf 'TERM=%s\\n' "$TERM"
            infocmp -x >/dev/null 2>&1 && echo INFOCMP=ok || echo INFOCMP=missing
            exec sleep 100
            """
        let argv = ["/bin/sh", "-c", script]
        let launch = ShellIntegrationLaunch(argv: argv, inherited: ProcessInfo.processInfo.environment)
        let terminal = try await connection.run(
            TerminalRunRequest(argv: launch.argv, environment: launch.environment, labels: ["owner": "zen-777-tests"]))
        let (_, grid) = try await attachedSurface(to: terminal)

        let term = await awaitLine(grid) { $0.hasPrefix("TERM=") }
        let info = await awaitLine(grid) { $0.hasPrefix("INFOCMP=") }
        XCTAssertEqual(term, "TERM=xterm-ghostty", "\(screen(grid).filter { !$0.isEmpty })")
        XCTAssertEqual(info, "INFOCMP=ok", "the bundled terminfo resolves xterm-ghostty")
    }
}

// The surface's keystrokes and size go to its attachment once there is one.
private final class SurfaceLink: ExternalTerminalIO, @unchecked Sendable {
    private let lock = NSLock()
    private var target: ServerAttachment?

    var attachment: ServerAttachment? {
        get { lock.withLock { target } }
        set { lock.withLock { target = newValue } }
    }

    func surfaceWrote(_ bytes: Data) { attachment?.write(bytes) }
    func surfaceResized(columns: Int, rows: Int) { attachment?.resize(columns: columns, rows: rows) }
    func surfaceTerminated() {}
}

private final class SurfaceSpy: TerminalSurfaceDelegate {
    var titles: [String] = []
    var cwds: [URL] = []
    var finished: [TerminalCommandResult] = []

    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
    func surface(_ s: TerminalSurface, cwdDidChange url: URL) { cwds.append(url) }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) { finished.append(result) }
}
