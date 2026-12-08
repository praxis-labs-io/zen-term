import AppKit
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A surface in a window attached to a zen-server terminal whose shell got ShellIntegrationLaunch's argv and env.
final class ServerShellIntegrationTests: ServedSurfaceTestCase {
    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = root.scratch
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "PS1='zen%# '\n".write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    }

    private func runZsh(integrated: Bool) async throws -> ServerTerminal {
        let argv = ["/bin/zsh", "-il"]
        let launch = ShellIntegrationLaunch(
            argv: argv, on: .thisMac(reported: nil),
            thisMac: ProcessInfo.processInfo.environment.merging(["ZDOTDIR": folder.path]) { $1 })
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
        let surface = mountedSurface(delegate: delegate)
        let link = SurfaceLink()
        let feed = surface.startExternal(TerminalSurfaceConfig(), host: link)
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        let grid = try XCTUnwrap(surface.grid)
        let host = try XCTUnwrap(surface.view as? GhosttyHostView)
        await waitUntil("the grid to take the view's size", timeout: Self.serverTimeout) {
            host.lastPushedFrameForTesting == host.bounds.size
                && grid.row(grid.viewportTop)?.cells.count == surface.cellMetrics?.columns
        }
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
        for attachment in attachments { attachment.detach() }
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
    private func promptRows(_ grid: TerminalGrid) -> Int {
        (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    @MainActor
    private func awaitIdlePrompt(
        _ surface: GhosttySurface, _ grid: TerminalGrid, count: Int = 1, file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        await waitUntil("\(count) idle prompts", timeout: Self.serverTimeout, file: file, line: line) {
            self.promptRows(grid) >= count && !surface.isBusy
        }
    }

    // `cat` runs until it reads end of input, so the command ends when the test ends it.
    @MainActor
    private func assertBusyThenIdle(_ surface: GhosttySurface, file: StaticString = #filePath, line: UInt = #line)
        async
    {
        type("cat\r")
        await waitUntil("a running command to read busy", timeout: Self.serverTimeout, file: file, line: line) {
            surface.isBusy
        }
        type("\u{4}")
        await waitUntil("the prompt to read idle", timeout: Self.serverTimeout, file: file, line: line) {
            !surface.isBusy
        }
    }

    @MainActor
    func test_zshMarksPromptsAndReportsBusyIdleExitCodeFolderAndTitleLive() async throws {
        let terminal = try await runZsh(integrated: true)
        let spy = SurfaceSpy()
        let (surface, grid) = try await attachedSurface(to: terminal, delegate: spy)
        await awaitIdlePrompt(surface, grid)
        await waitUntil("the starting folder", timeout: Self.serverTimeout) {
            spy.cwds.last?.lastPathComponent == self.folder.lastPathComponent
        }

        type("cd sub\r")
        await waitUntil("the folder after cd", timeout: Self.serverTimeout) {
            spy.cwds.last?.lastPathComponent == "sub"
        }

        await assertBusyThenIdle(surface)
        XCTAssertTrue(spy.titles.contains { $0.contains("cat") }, "the running command's title: \(spy.titles)")
        XCTAssertGreaterThanOrEqual(promptRows(grid), 3)

        type("false\r")
        await waitUntil("the exit code", timeout: Self.serverTimeout) { spy.finished.last?.exitCode == 1 }
    }

    @MainActor
    func test_zshKeepsPromptsFolderTitleAndBusyAfterAReattach() async throws {
        let terminal = try await runZsh(integrated: true)
        let (first, firstGrid) = try await attachedSurface(to: terminal)
        await awaitIdlePrompt(first, firstGrid)
        type("cd sub\r")
        await awaitIdlePrompt(first, firstGrid, count: 2)
        let livePrompts = promptRows(firstGrid)
        detachAll()

        let spy = SurfaceSpy()
        let (surface, grid) = try await attachedSurface(to: terminal, delegate: spy)
        await waitUntil("\(livePrompts) prompt rows and a folder", timeout: Self.serverTimeout) {
            self.promptRows(grid) == livePrompts && spy.cwds.last != nil
        }
        XCTAssertEqual(spy.cwds.last?.lastPathComponent, "sub", "the folder survives the reattach")
        XCTAssertFalse(spy.titles.isEmpty, "the title survives the reattach")
        XCTAssertFalse(surface.isBusy, "an idle shell reads idle right after a reattach")

        await assertBusyThenIdle(surface)
        type("false\r")
        await waitUntil("the exit code after a reattach", timeout: Self.serverTimeout) {
            spy.finished.last?.exitCode == 1
        }
    }

    @MainActor
    func test_zshWithoutTheIntegrationMarksNoPromptAndReadsBusy() async throws {
        let terminal = try await runZsh(integrated: false)
        let (surface, grid) = try await attachedSurface(to: terminal)
        let line = await awaitLine(grid) { $0.hasPrefix("zen%") }
        XCTAssertNotNil(line, "the shell never prompted: \(screen(grid).filter { !$0.isEmpty })")
        type("echo zen-$((6 * 7))\r")
        await waitUntil("the command's output and the next prompt", timeout: Self.serverTimeout) {
            let lines = self.screen(grid)
            return lines.contains("zen-42") && lines.last { !$0.isEmpty }?.hasPrefix("zen%") == true
        }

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
        let launch = ShellIntegrationLaunch(
            argv: argv, on: .thisMac(reported: nil), thisMac: ProcessInfo.processInfo.environment)
        let terminal = try await connection.run(
            TerminalRunRequest(argv: launch.argv, environment: launch.environment, labels: ["owner": "zen-777-tests"]))
        let (_, grid) = try await attachedSurface(to: terminal)

        let term = await awaitLine(grid) { $0.hasPrefix("TERM=") }
        let info = await awaitLine(grid) { $0.hasPrefix("INFOCMP=") }
        XCTAssertEqual(term, "TERM=xterm-ghostty", "\(screen(grid).filter { !$0.isEmpty })")
        XCTAssertEqual(info, "INFOCMP=ok", "the bundled terminfo resolves xterm-ghostty")
    }
}

private final class SurfaceSpy: TerminalSurfaceDelegate {
    var titles: [String] = []
    var cwds: [URL] = []
    var finished: [TerminalCommandResult] = []

    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
    func surface(_ s: TerminalSurface, cwdDidChange url: URL) { cwds.append(url) }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) { finished.append(result) }
}
