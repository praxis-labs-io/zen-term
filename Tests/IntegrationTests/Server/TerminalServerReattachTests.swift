import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane's terminal shown again after a relaunch or a server restart, at a pane width the test fixes.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerReattachTests: ServedSurfaceSuite {
    // Wider than a surface's provisional grid, narrower than `columns`, so a replay at the wrong width splits it.
    private static let wideText = "zen-" + String(repeating: "0123456789", count: 5) + "abcdef"
    private static let columns = 70

    private var paneWidth: CGFloat?
    private var paneRows = 0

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

    private func settledMetrics(_ surface: GhosttySurface) async throws -> TerminalCellMetrics {
        await waitUntil("the surface to start", timeout: Self.serverTimeout) { surface.cellMetrics != nil }
        return try #require(surface.cellMetrics)
    }

    // A probe surface measures the cell, so every pane lays out at `columns`.
    private func pane(delegate: TerminalSurfaceDelegate? = nil) async throws -> GhosttySurface {
        if paneWidth == nil {
            let probe = mountedSurface(delegate: nil)
            probe.start(TerminalSurfaceConfig(command: "/bin/cat"))
            let metrics = try await settledMetrics(probe)
            probe.view.removeFromSuperview()
            probe.terminate(by: .agent)
            paneWidth = 2 * metrics.gridInset + CGFloat(Self.columns) * metrics.cellWidth + 1
            paneRows = metrics.rows
        }
        let surface = mountedSurface(delegate: delegate)
        surface.view.frame.size.width = try #require(paneWidth)
        return surface
    }

    private func assertColumns(_ surface: GhosttySurface) async {
        await waitUntil("the pane to take \(Self.columns) columns", timeout: Self.serverTimeout) {
            surface.cellMetrics?.columns == Self.columns
        }
    }

    // A shell started at any other size redraws its prompt when the pane's attach resizes it, adding a prompt row.
    private func started(_ config: TerminalSurfaceConfig) async throws -> (GhosttySurface, String) {
        let server = terminalServer()
        let surface = try await pane()
        let labels = ["owner": tag]
        var request = TerminalServer.request(
            running: try #require(config.command), for: config, labels: labels, on: .thisMac(reported: nil),
            thisMac: ProcessInfo.processInfo.environment)
        request.columns = Self.columns
        request.rows = paneRows
        let terminal = try await connection.run(request)
        server.reattach(surface, to: terminal.address, config, labels: labels)
        await assertColumns(surface)
        return (surface, terminal.address)
    }

    // What a quit and relaunch do to a pane: the old app lets go of its terminal, and a new one shows it again.
    private func relaunched(
        _ surface: GhosttySurface, at address: String, _ config: TerminalSurfaceConfig,
        delegate: TerminalSurfaceDelegate? = nil, droppingLabelReads: Int = 0, beforeAttach: () -> Void = {}
    ) async throws -> GhosttySurface {
        server?.detachAll()
        server?.close()
        surface.view.removeFromSuperview()
        surface.terminate(by: .agent)
        let server = terminalServer()
        server.labelReadsToDropForTesting = droppingLabelReads
        let shown = try await pane(delegate: delegate)
        _ = try await server.relaunchTerminals()
        server.reattach(shown, to: address, config, labels: ["owner": tag])
        beforeAttach()
        await assertColumns(shown)
        return shown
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

    private func lines(_ surface: TerminalSurface, last count: Int = 40) -> [String] {
        (surface.text(lastLines: count) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    private func copies(of line: String, in surface: TerminalSurface) -> Int {
        lines(surface, last: 5000).filter { $0 == line }.count
    }

    private func awaitPrompt(
        _ surface: GhosttySurface, prompts: Int = 1, timeout: Duration = ServedSurfaceSuite.serverTimeout,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil("\(prompts) idle prompts", timeout: timeout, sourceLocation: sourceLocation) {
            self.promptRows(surface) >= prompts && !surface.isBusy
        }
    }

    private func echo(_ word: String, in surface: GhosttySurface) async {
        surface.paste("echo \(word)")
        surface.submit()
        await waitUntil("\(word) and the prompt after it", timeout: .seconds(30)) {
            self.copies(of: word, in: surface) >= 1 && !surface.isBusy
        }
    }

    @Test func aRelaunchReattachesThePane_withItsScreenScrollbackModesLabelsAndParent() async throws {
        let config = sh("seq 1 300; printf 'zen-%s\\n' ready; printf '\\033[?2004h'; exec cat -v")
        let (surface, address) = try await started(config)
        await waitUntil("the program's ready line", timeout: Self.serverTimeout) {
            surface.text(lastLines: 400)?.contains("zen-ready") == true
        }
        let before = try await connection.terminal(address)
        let parent = try await connection.run(TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": tag]))
        try await connection.label(address, [ServerLabel.parent: parent.address])
        let labels = LabelSpy(missing: ["kind": "helper"])
        let standIn = try TestServerRoot()
        defer { standIn.end() }
        let line = try StandInLine(standIn)
        #expect(try await root.hc(["machine", "add", "--via", line.via.path, "--name", "standin"]) == 0)

        var listed: [[String: String]] = []
        let shown = try await relaunched(surface, at: address, config, delegate: labels, droppingLabelReads: 1) {
            listed = labels.loaded
        }

        await waitUntil("the reattached screen", timeout: Self.serverTimeout) {
            shown.text(lastLines: 400)?.contains("zen-ready") == true
        }
        #expect(server?.address(of: shown) == address, "the pane did not reattach to its terminal")
        let after = try await connection.terminal(address)
        #expect(after.pid == before.pid)
        #expect(lines(shown, last: 400).contains("1"), "the scrollback did not come back")
        #expect(listed == [["owner": tag]], "the pane waited for its attach, or named a parent no pane shows")
        await waitUntil("the labels the pane asked for", timeout: Self.serverTimeout) {
            labels.loaded.last == ["owner": tag, "kind": "helper"]
        }
        let held = try await connection.terminal(address).labels
        #expect(held["kind"] == "helper")
        #expect(held[ServerLabel.parent] == parent.address, "the parent's address became a pane token")
        let parentPane = try await pane()
        server?.reattach(
            parentPane, to: parent.address, sh("exec cat"), labels: ["owner": tag, ServerLabel.pane: "77"])
        #expect(
            labels.loaded.last == ["owner": tag, "kind": "helper", ServerLabel.parent: "77"],
            "the child never learned its parent pane's new token")
        let core = try #require(connection.coreID)
        var remoteConfig = sh("exec cat")
        remoteConfig.machine = "standin"
        let written = try #require(server).runRequest(
            running: "cat", for: remoteConfig, labels: [ServerLabel.parent: "77"])
        #expect(written.labels[ServerLabel.parent] == "\(core)/\(parent.address)")
        #expect(written.caller == parent.address, "the other machine's server never recorded the parent here")
        var remote = TerminalRunRequest(argv: ["/bin/cat"], labels: written.labels.merging(["owner": tag]) { $1 })
        remote.on = "standin"
        let remoteChild = try await connection.run(remote)
        let remoteLabels = LabelSpy(missing: [:])
        server?.reattach(
            try await pane(delegate: remoteLabels), to: remoteChild.address, remoteConfig, labels: ["owner": tag])
        await waitUntil("the other machine's child to learn its parent pane", timeout: Self.serverTimeout) {
            remoteLabels.loaded.last?[ServerLabel.parent] == "77"
        }
        let legacy = try await connection.run(TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": tag]))
        let legacyLabels = LabelSpy(missing: ["zen.name": "legacy", ServerLabel.parent: "88"])
        server?.reattach(
            try await pane(delegate: legacyLabels), to: legacy.address, sh("exec cat"), labels: ["owner": tag])
        await waitUntil("the legacy pane's labels read", timeout: Self.serverTimeout) { !legacyLabels.loaded.isEmpty }
        #expect(
            try await connection.terminal(legacy.address).labels["zen.name"] == nil,
            "a record was written before its parent pane had an address")
        let later = try await connection.run(TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": tag]))
        server?.reattach(
            try await pane(), to: later.address, sh("exec cat"), labels: ["owner": tag, ServerLabel.pane: "88"])
        await waitUntil("the record written once its parent pane has an address", timeout: Self.serverTimeout) {
            let held = try? await connection.terminal(legacy.address).labels
            return held?["zen.name"] == "legacy" && held?[ServerLabel.parent] == later.address
        }
        shown.paste("pasted")
        await waitUntil("bracketed paste to survive the relaunch", timeout: Self.serverTimeout) {
            shown.text(lastLines: 5)?.contains("[200~pasted") == true
        }
    }

    @Test func aLineWiderThanANewSurface_isStillOneRowAfterARelaunch() async throws {
        let config = sh("printf '%s\\n' \(Self.wideText); exec cat")
        let (surface, address) = try await started(config)
        await waitUntil("the wide line", timeout: Self.serverTimeout) {
            surface.text(lastLines: 40)?.contains("zen-0123") == true
        }
        #expect(
            rowTexts(surface).contains { $0.contains(Self.wideText) }, "the wide line was split before the relaunch")

        let shown = try await relaunched(surface, at: address, config)

        await waitUntil("the reattached screen", timeout: Self.serverTimeout) {
            shown.text(lastLines: 40)?.contains("zen-0123") == true
        }
        #expect(
            rowTexts(shown).contains { $0.contains(Self.wideText) },
            "the relaunch split the wide line: \(rowTexts(shown))")
    }

    @Test func aLineWiderThanItsPane_staysOneLineAfterARelaunch_besideARightPrompt() async throws {
        let long = "zen-" + String(repeating: "0123456789", count: 40)
        let config = try zsh(rc: "PS1='%# '\nRPROMPT='right'\n")
        let (surface, address) = try await started(config)
        await awaitPrompt(surface)
        surface.paste("printf '%s\\n' \(long)")
        surface.submit()
        await awaitPrompt(surface, prompts: 2)
        let screen = lines(surface)
        let rows = rowTexts(surface)
        let prompts = promptRows(surface)
        #expect(
            screen.contains(long),
            Comment(
                rawValue: "the long line was split before the relaunch, \(prompts) prompt rows at "
                    + "\(String(describing: surface.cellMetrics?.columns)) columns: \(screen), rows: \(rows)"))

        let shown = try await relaunched(surface, at: address, config)

        await waitUntil("the long line, unwrapped, after the relaunch", timeout: Self.serverTimeout) {
            self.lines(shown).contains(long)
        }
    }

    @Test func aShellAtItsPromptReattaches_withItsPromptRowsMarked_andReadsIdle() async throws {
        let config = try zsh(rc: "PS1='\(Self.wideText) %# '\n")
        let (surface, address) = try await started(config)
        await awaitPrompt(surface)
        surface.submit()
        await awaitPrompt(surface, prompts: 2)
        let livePrompts = promptRows(surface)
        #expect(
            rowTexts(surface) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "a prompt was split before the relaunch")

        let shown = try await relaunched(surface, at: address, config)

        await waitUntil("the reattached prompts", timeout: Self.serverTimeout) { self.promptRows(shown) >= livePrompts }
        #expect(promptRows(shown) == livePrompts, "the reattached screen lost its prompt rows")
        #expect(
            rowTexts(shown) { $0.prompt == .start }.allSatisfy { $0.contains(Self.wideText) },
            "the relaunch split a prompt: \(rowTexts(shown))")
        #expect(!shown.isBusy, "a shell at its prompt reads busy after a reattach")
        #expect(server?.address(of: shown) == address)
    }

    @Test func twoRelaunchesAtAPrompt_leaveOneCopyOfThePanesHistory_andItsPromptMarks() async throws {
        let config = try zsh(rc: "PS1='\(Self.wideText) %# '\n")
        var (surface, address) = try await started(config)
        await awaitPrompt(surface)
        await echo("zen-history", in: surface)
        #expect(
            rowTexts(surface) { $0.wraps }.contains { $0.contains(Self.wideText) },
            "the prompt and its command fit one row: \(rowTexts(surface))")

        for _ in 1...2 {
            surface = try await relaunched(surface, at: address, config)
            await awaitPrompt(surface, prompts: 2, timeout: .seconds(30))
            #expect(promptRows(surface) == 2, "the relaunch moved a prompt's start: \(rowTexts(surface))")
            #expect(server?.address(of: surface) == address, "the pane did not reattach to its terminal")
        }

        #expect(copies(of: "zen-history", in: surface) == 1, Comment(rawValue: surface.text(lastLines: 60) ?? ""))
    }

    @Test func twoServerRestartsAtAPrompt_leaveOneCopyOfTheScreen() async throws {
        let (surface, _) = try await started(try zsh(rc: "PS1='zen%# '\n"))
        await awaitPrompt(surface)
        await echo("zen-screen", in: surface)

        for round in 1...2 {
            let status = try await root.hc(["server", "restart"])
            #expect(status == 0)
            await echo("zen-restart-\(round)", in: surface)
        }

        #expect(copies(of: "zen-screen", in: surface) == 1, Comment(rawValue: surface.text(lastLines: 60) ?? ""))
        #expect(copies(of: "zen-restart-1", in: surface) == 1, Comment(rawValue: surface.text(lastLines: 60) ?? ""))
    }
}

private final class LabelSpy: TerminalSurfaceDelegate {
    let missing: [String: String]
    var loaded: [[String: String]] = []

    init(missing: [String: String]) { self.missing = missing }

    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        loaded.append(labels)
        return missing.filter { labels[$0.key] != $0.value }
    }
}
