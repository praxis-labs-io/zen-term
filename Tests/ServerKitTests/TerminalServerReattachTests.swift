import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// A pane's terminal shown again after a relaunch or a server restart, at a pane width the test fixes.
final class TerminalServerReattachTests: ServedSurfaceTestCase {
    // Wider than a surface's provisional grid, narrower than `columns`, so a replay at the wrong width splits it.
    private static let wideText = "zen-" + String(repeating: "0123456789", count: 5) + "abcdef"
    private static let columns = 70

    private var zshConfig: URL { root.url.appendingPathComponent("z") }

    // Named zsh so shell integration still applies. Ghostty's zsh integration takes ZDOTDIR and hands back
    // GHOSTTY_ZSH_ZDOTDIR, so the config folder goes in whichever one the integration left.
    private func zsh(rc: String) throws -> TerminalSurfaceConfig {
        try FileManager.default.createDirectory(at: zshConfig, withIntermediateDirectories: true)
        try Data(rc.utf8).write(to: zshConfig.appendingPathComponent(".zshrc"))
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
        return TerminalSurfaceConfig(command: zsh.path, args: ["-l", "-i"], workingDirectory: root.scratch)
    }

    private func sh(_ script: String) -> TerminalSurfaceConfig {
        TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: root.scratch)
    }

    private var paneWidth: CGFloat?
    private var paneRows = 0

    @MainActor
    private func settledMetrics(_ surface: GhosttySurface) async throws -> TerminalCellMetrics {
        let started = await waitFor { surface.cellMetrics != nil }
        try XCTSkipIf(!started, "the surface never started")
        return try XCTUnwrap(surface.cellMetrics)
    }

    // A probe surface measures the cell, so every pane lays out at `columns`.
    @MainActor
    private func pane() async throws -> GhosttySurface {
        if paneWidth == nil {
            let probe = mountedSurface(delegate: nil)
            probe.start(TerminalSurfaceConfig(command: "/bin/cat"))
            let metrics = try await settledMetrics(probe)
            probe.view.removeFromSuperview()
            probe.terminate()
            paneWidth = 2 * metrics.gridInset + CGFloat(Self.columns) * metrics.cellWidth + 1
            paneRows = metrics.rows
        }
        let surface = mountedSurface(delegate: nil)
        surface.view.frame.size.width = try XCTUnwrap(paneWidth)
        return surface
    }

    @MainActor
    private func assertColumns(_ surface: GhosttySurface) async {
        let sized = await waitFor { surface.cellMetrics?.columns == Self.columns }
        XCTAssertTrue(sized, "the pane never took \(Self.columns) columns: \(String(describing: surface.cellMetrics))")
    }

    // A shell started at any other size redraws its prompt when the pane's attach resizes it, adding a prompt row.
    @MainActor
    private func started(_ config: TerminalSurfaceConfig) async throws -> (GhosttySurface, String) {
        let server = root.terminalServer()
        self.server = server
        let surface = try await pane()
        let labels = ["owner": tag]
        var request = try XCTUnwrap(
            TerminalServer.request(for: config, labels: labels, inherited: ProcessInfo.processInfo.environment))
        request.columns = Self.columns
        request.rows = paneRows
        let terminal = try await connection.run(request)
        server.reattach(surface, to: terminal.address, config, labels: labels)
        await assertColumns(surface)
        return (surface, terminal.address)
    }

    // What a quit and relaunch do to a pane: the old app lets go of its terminal, and a new one shows it again.
    @MainActor
    private func relaunched(_ surface: GhosttySurface, at address: String, _ config: TerminalSurfaceConfig)
        async throws -> GhosttySurface
    {
        server?.detachAll()
        server?.close()
        surface.view.removeFromSuperview()
        surface.terminate()
        let server = root.terminalServer()
        self.server = server
        let shown = try await pane()
        server.reattach(shown, to: address, config, labels: ["owner": tag])
        await assertColumns(shown)
        return shown
    }

    @MainActor
    private func promptRows(_ surface: TerminalSurface) -> Int {
        guard let grid = surface.grid else { return 0 }
        return (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    @MainActor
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

    @MainActor
    private func lines(_ surface: TerminalSurface, last count: Int = 40) -> [String] {
        (surface.text(lastLines: count) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    @MainActor
    private func copies(of line: String, in surface: TerminalSurface) -> Int {
        lines(surface, last: 5000).filter { $0 == line }.count
    }

    @MainActor
    private func atPrompt(_ surface: GhosttySurface, prompts: Int = 1, timeout: TimeInterval = 20) async -> Bool {
        await waitFor(timeout) { self.promptRows(surface) >= prompts && !surface.isBusy }
    }

    @MainActor
    private func echo(_ word: String, in surface: GhosttySurface) async {
        surface.paste("echo \(word)")
        surface.submit()
        let echoed = await waitFor(30) { self.copies(of: word, in: surface) >= 1 && !surface.isBusy }
        XCTAssertTrue(echoed, "\(word) and the prompt after it never showed")
    }

    @MainActor
    func test_aRelaunchReattachesThePane_withItsScreenScrollbackAndModes() async throws {
        let config = sh("seq 1 300; printf 'zen-%s\\n' ready; printf '\\033[?2004h'; exec cat -v")
        let (surface, address) = try await started(config)
        let ready = await waitFor { surface.text(lastLines: 400)?.contains("zen-ready") == true }
        XCTAssertTrue(ready, "the program's ready line never showed")
        let before = try await connection.terminal(address)

        let shown = try await relaunched(surface, at: address, config)

        let back = await waitFor { shown.text(lastLines: 400)?.contains("zen-ready") == true }
        XCTAssertTrue(back, "the reattached screen never showed")
        XCTAssertEqual(server?.address(of: shown), address, "the pane did not reattach to its terminal")
        let after = try await connection.terminal(address)
        XCTAssertEqual(after.pid, before.pid)
        XCTAssertTrue(lines(shown, last: 400).contains("1"), "the scrollback did not come back")
        shown.paste("pasted")
        let bracketed = await waitFor { shown.text(lastLines: 5)?.contains("[200~pasted") == true }
        XCTAssertTrue(bracketed, "bracketed paste did not survive the relaunch")
    }

    @MainActor
    func test_aLineWiderThanANewSurface_isStillOneRowAfterARelaunch() async throws {
        let config = sh("printf '%s\\n' \(Self.wideText); exec cat")
        let (surface, address) = try await started(config)
        let printed = await waitFor { surface.text(lastLines: 40)?.contains("zen-0123") == true }
        XCTAssertTrue(printed, "the wide line never showed")
        XCTAssertTrue(
            rowTexts(surface).contains { $0.contains(Self.wideText) }, "the wide line was split before the relaunch")

        let shown = try await relaunched(surface, at: address, config)

        let back = await waitFor { shown.text(lastLines: 40)?.contains("zen-0123") == true }
        XCTAssertTrue(back, "the reattached screen never showed")
        XCTAssertTrue(
            rowTexts(shown).contains { $0.contains(Self.wideText) },
            "the relaunch split the wide line: \(rowTexts(shown))")
    }

    @MainActor
    func test_aLineWiderThanItsPane_staysOneLineAfterARelaunch_besideARightPrompt() async throws {
        let long = "zen-" + String(repeating: "0123456789", count: 40)
        let config = try zsh(rc: "PS1='%# '\nRPROMPT='right'\n")
        let (surface, address) = try await started(config)
        let prompted = await atPrompt(surface)
        XCTAssertTrue(prompted, "the shell never prompted")
        surface.paste("printf '%s\\n' \(long)")
        surface.submit()
        let next = await atPrompt(surface, prompts: 2)
        XCTAssertTrue(next, "the prompt after the long line never showed")
        let screen = lines(surface)
        let rows = rowTexts(surface)
        let prompts = promptRows(surface)
        XCTAssertTrue(
            screen.contains(long),
            "the long line was split before the relaunch, \(prompts) prompt rows at "
                + "\(String(describing: surface.cellMetrics?.columns)) columns: \(screen), rows: \(rows)")

        let shown = try await relaunched(surface, at: address, config)

        let back = await waitFor { self.lines(shown).contains(long) }
        XCTAssertTrue(back, "the relaunch hard-wrapped the long line: \(lines(shown))")
    }

    @MainActor
    func test_aShellAtItsPromptReattaches_withItsPromptRowsMarked_andReadsIdle() async throws {
        let config = try zsh(rc: "PS1='\(Self.wideText) %# '\n")
        let (surface, address) = try await started(config)
        let prompted = await atPrompt(surface)
        XCTAssertTrue(prompted, "the shell never prompted")
        surface.submit()
        let second = await atPrompt(surface, prompts: 2)
        XCTAssertTrue(second, "the second prompt never showed")
        let livePrompts = promptRows(surface)
        XCTAssertTrue(
            rowTexts(surface) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "a prompt was split before the relaunch")

        let shown = try await relaunched(surface, at: address, config)

        let back = await waitFor { self.promptRows(shown) >= livePrompts }
        XCTAssertTrue(back, "the reattached prompts never showed")
        XCTAssertEqual(promptRows(shown), livePrompts, "the reattached screen lost its prompt rows")
        XCTAssertTrue(
            rowTexts(shown) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "the relaunch split a prompt: \(rowTexts(shown))")
        XCTAssertFalse(shown.isBusy, "a shell at its prompt reads busy after a reattach")
        XCTAssertEqual(server?.address(of: shown), address)
    }

    @MainActor
    func test_twoRelaunchesAtAPrompt_leaveOneCopyOfThePanesHistory_andItsPromptMarks() async throws {
        let config = try zsh(rc: "PS1='\(Self.wideText) %# '\n")
        var (surface, address) = try await started(config)
        let prompted = await atPrompt(surface)
        XCTAssertTrue(prompted, "the shell never prompted")
        await echo("zen-history", in: surface)
        XCTAssertTrue(
            rowTexts(surface) { $0.wraps }.contains { $0.contains(Self.wideText) },
            "the prompt and its command fit one row: \(rowTexts(surface))")

        for _ in 1...2 {
            surface = try await relaunched(surface, at: address, config)
            let back = await atPrompt(surface, prompts: 2, timeout: 30)
            XCTAssertTrue(back, "the reattached prompt never showed")
            XCTAssertEqual(promptRows(surface), 2, "the relaunch moved a prompt's start: \(rowTexts(surface))")
            XCTAssertEqual(server?.address(of: surface), address, "the pane did not reattach to its terminal")
        }

        XCTAssertEqual(copies(of: "zen-history", in: surface), 1, surface.text(lastLines: 60) ?? "")
    }

    @MainActor
    func test_twoServerRestartsAtAPrompt_leaveOneCopyOfTheScreen() async throws {
        let (surface, _) = try await started(try zsh(rc: "PS1='zen%# '\n"))
        let prompted = await atPrompt(surface)
        XCTAssertTrue(prompted, "the shell never prompted")
        await echo("zen-screen", in: surface)

        for round in 1...2 {
            let status = try await root.hc(["server", "restart"])
            XCTAssertEqual(status, 0)
            await echo("zen-restart-\(round)", in: surface)
        }

        XCTAssertEqual(copies(of: "zen-screen", in: surface), 1, surface.text(lastLines: 60) ?? "")
        XCTAssertEqual(copies(of: "zen-restart-1", in: surface), 1, surface.text(lastLines: 60) ?? "")
    }
}
