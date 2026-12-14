import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A surface in a window attached to a zen-server terminal whose shell got ShellIntegrationLaunch's argv and env.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class ServerShellIntegrationTests: ServedSurfaceSuite {
    private var folder: URL { root.scratch }

    override init() async throws {
        try await super.init()
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "PS1='zen%# '\n".write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    }

    private func runZsh(integrated: Bool) async throws -> ServerTerminal {
        let argv = ["/bin/zsh", "-il"]
        let launch = ShellIntegrationLaunch(
            argv: argv, on: .thisMac(reported: nil),
            thisMac: ProcessInfo.processInfo.environment.merging(["ZDOTDIR": folder.path]) { $1 },
            appBin: ShellIntegrationLaunch.executableDirectory)
        #expect(launch.shell == .zsh)
        return try await connection.run(
            TerminalRunRequest(
                argv: integrated ? launch.argv : argv, cwd: folder.path,
                environment: integrated ? launch.environment : ["ZDOTDIR": folder.path],
                labels: ["owner": "zen-777-tests"]))
    }

    private func attachedSurface(to terminal: ServerTerminal, delegate: TerminalSurfaceDelegate? = nil) async throws
        -> (GhosttySurface, TerminalGrid)
    {
        let surface = mountedSurface(delegate: delegate)
        let link = SurfaceLink()
        let feed = surface.startExternal(TerminalSurfaceConfig(), host: link)
        try #require(surface.surfacePtr != nil, "ghostty_surface_new failed")
        let grid = try #require(surface.grid)
        let host = try #require(surface.view as? GhosttyHostView)
        await waitUntil("the grid to take the view's size", timeout: Self.serverTimeout) {
            host.lastPushedFrameForTesting == host.bounds.size
                && grid.row(grid.viewportTop)?.cells.count == surface.cellMetrics?.columns
        }
        let metrics = try #require(surface.cellMetrics)
        let attachment = try await connection.attach(
            terminal.address, columns: metrics.columns, rows: metrics.rows, history: 200
        ) { event in
            if case .output(let bytes, _) = event { feed.feed(bytes) }
        }
        link.attachment = attachment
        attachments.append(attachment)
        surface.focus()
        surface.setFocused(true)
        return (surface, grid)
    }

    private func detachAll() {
        for attachment in attachments { attachment.detach() }
        attachments = []
        for surface in host.surfaces { host.dispose(surface) }
    }

    private func type(_ text: String) {
        attachments.last?.write(Data(text.utf8))
    }

    private func promptRows(_ grid: TerminalGrid) -> Int {
        (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    private func awaitIdlePrompt(
        _ surface: GhosttySurface, _ grid: TerminalGrid, count: Int = 1,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil("\(count) idle prompts", timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            promptRows(grid) >= count && !surface.isBusy
        }
    }

    // `cat` runs until it reads end of input, so the command ends when the test ends it.
    private func assertBusyThenIdle(_ surface: GhosttySurface, sourceLocation: SourceLocation = #_sourceLocation)
        async
    {
        type("cat\r")
        await waitUntil("a running command to read busy", timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            surface.isBusy
        }
        type("\u{4}")
        await waitUntil("the prompt to read idle", timeout: Self.serverTimeout, sourceLocation: sourceLocation) {
            !surface.isBusy
        }
    }

    @Test func zshMarksPromptsAndReportsBusyIdleExitCodeFolderAndTitleLive() async throws {
        let terminal = try await runZsh(integrated: true)
        let spy = SurfaceSpy()
        let (surface, grid) = try await attachedSurface(to: terminal, delegate: spy)
        await awaitIdlePrompt(surface, grid)
        await waitUntil("the starting folder", timeout: Self.serverTimeout) {
            spy.cwds.last?.lastPathComponent == folder.lastPathComponent
        }

        type("cd sub\r")
        await waitUntil("the folder after cd", timeout: Self.serverTimeout) {
            spy.cwds.last?.lastPathComponent == "sub"
        }

        await assertBusyThenIdle(surface)
        #expect(spy.titles.contains { $0.contains("cat") }, "the running command's title: \(spy.titles)")
        #expect(promptRows(grid) >= 3)

        type("false\r")
        await waitUntil("the exit code", timeout: Self.serverTimeout) { spy.finished.last?.exitCode == 1 }
    }

    @Test func zshKeepsPromptsFolderTitleAndBusyAfterAReattach() async throws {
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
            promptRows(grid) == livePrompts && spy.cwds.last != nil
        }
        #expect(spy.cwds.last?.lastPathComponent == "sub", "the folder survives the reattach")
        #expect(!spy.titles.isEmpty, "the title survives the reattach")
        #expect(!surface.isBusy, "an idle shell reads idle right after a reattach")

        await assertBusyThenIdle(surface)
        type("false\r")
        await waitUntil("the exit code after a reattach", timeout: Self.serverTimeout) {
            spy.finished.last?.exitCode == 1
        }
    }

    @Test func zshWithoutTheIntegrationMarksNoPromptAndReadsBusy() async throws {
        let terminal = try await runZsh(integrated: false)
        let (surface, grid) = try await attachedSurface(to: terminal)
        let line = await awaitLine(grid) { $0.hasPrefix("zen%") }
        #expect(line != nil, "the shell never prompted: \(screen(grid).filter { !$0.isEmpty })")
        type("echo zen-$((6 * 7))\r")
        await waitUntil("the command's output and the next prompt", timeout: Self.serverTimeout) {
            let lines = screen(grid)
            return lines.contains("zen-42") && lines.last { !$0.isEmpty }?.hasPrefix("zen%") == true
        }

        #expect(promptRows(grid) == 0)
        #expect(surface.isBusy, "a shell with no prompt marks reads busy")
    }

    @Test func aProgramSeesXterm256colorAndInfocmpResolvesIt() async throws {
        let script = """
            printf 'TERM=%s\\n' "$TERM"
            infocmp -x >/dev/null 2>&1 && echo INFOCMP=ok || echo INFOCMP=missing
            exec sleep 100
            """
        let argv = ["/bin/sh", "-c", script]
        let launch = ShellIntegrationLaunch(
            argv: argv, on: .thisMac(reported: nil), thisMac: ProcessInfo.processInfo.environment,
            appBin: ShellIntegrationLaunch.executableDirectory)
        let terminal = try await connection.run(
            TerminalRunRequest(argv: launch.argv, environment: launch.environment, labels: ["owner": "zen-777-tests"]))
        let (_, grid) = try await attachedSurface(to: terminal)

        let term = await awaitLine(grid) { $0.hasPrefix("TERM=") }
        let info = await awaitLine(grid) { $0.hasPrefix("INFOCMP=") }
        #expect(term == "TERM=xterm-256color", "\(screen(grid).filter { !$0.isEmpty })")
        #expect(info == "INFOCMP=ok", "xterm-256color resolves with the bundled TERMINFO set")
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
