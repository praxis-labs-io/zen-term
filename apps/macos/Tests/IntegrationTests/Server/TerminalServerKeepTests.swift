import AppKit
import ServerTestSupport
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// Panes whose programs the server loses with its holder, as a reboot loses them.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerKeepTests: ServedSurfaceSuite {
    private static let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    private static let reporter = #"""
        #!/bin/sh
        report() {
            body="pid=$$:time=$(date +%s):$1"
            mac=$(printf '%s:%s' "$body" "$OSC7577_TOKEN" | shasum -a 256)
            printf '\033]7577;%s:mac=%s\033\\' "$body" "${mac%% *}"
        }
        encode() { printf '%s' "$1" | base64 | tr -d '\r\n'; }
        if [ "$1" = resumed ]; then
            echo "$2" > "$KEEP_TEST_PROOF"
            echo RESUMED-$((40 + 2))
        else
            report "argv=$(encode /bin/sh),$(encode "$0"),$(encode resumed),$(encode "two words")"
            echo REPORTED-$((40 + 2))
        fi
        read -r line
        """#

    private let recorder = LinkStateRecorder()

    @Test func keptTerminalsRecoverTheirShellAndResumeRecipeAfterHolderLoss() async throws {
        let (resuming, proof) = try await startedResumeProgram()
        let bash = try await startedBash()

        let kept = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag], keep: true))
        try root.setShell("[]")
        try await loseProgram(of: kept.address)
        let server = terminalServer()
        server.attachRetryDelays = Array(repeating: 0.01, count: 5)
        let surface = mountedSurface(delegate: recorder)

        server.reattach(
            surface, to: kept.address, TerminalSurfaceConfig(command: "/bin/sh", workingDirectory: root.scratch),
            labels: [ServerLabel.pane: "7", "owner": tag])
        let pastTheRetries = server.attachRetryDelays.count + 2
        await waitUntil(
            "the pane to keep attaching to a terminal the server still keeps", timeout: Self.serverTimeout
        ) {
            (server.linkForTesting(of: surface)?.attemptsForTesting ?? 0) >= pastTheRetries
                && surface.linkState == .reconnecting
        }
        #expect(!recorder.exited, "the pane gave up on a terminal the server still keeps")
        #expect(server.address(of: surface) == kept.address)

        try root.setShell(#"["/bin/sh"]"#)
        await waitUntil("the pane to attach to the new shell", timeout: Self.serverTimeout) {
            surface.linkState == .connected
        }
        surface.paste("echo BACK-$((20 + 22))")
        surface.submit()
        let grid = try #require(surface.grid)
        let answered = await awaitLine(grid) { $0.contains("BACK-42") }
        #expect(answered != nil, "\(screen(grid).joined(separator: "\n"))")
        #expect(!recorder.exited)
        await waitUntil("the saved recipe to resume", timeout: Self.serverTimeout) {
            (try? await self.connection.read(resuming.address, lines: 100).text)?.contains("RESUMED-42") == true
        }
        #expect(try String(contentsOf: proof, encoding: .utf8) == "two words\n")
        if let bash { try await expectRecoveredBash(bash) }
    }

    private func startedResumeProgram() async throws -> (ServerTerminal, URL) {
        let script = root.scratch.appendingPathComponent("reporter")
        try Data(Self.reporter.utf8).write(to: script)
        let proof = root.scratch.appendingPathComponent("proof")
        let kept = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", script.path, "first"], cwd: root.scratch.path,
                environment: ["KEEP_TEST_PROOF": proof.path], labels: ["owner": "keep-tests"], keep: true))
        await waitUntil("the server to save the resume command", timeout: Self.serverTimeout) {
            (try? self.root.terminalsFile().contains("two words")) == true
        }
        return (kept, proof)
    }

    private func startedBash() async throws -> ServerTerminal? {
        guard let bash = Self.modernBash else { return nil }
        let home = root.scratch.appendingPathComponent("home")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let argv = [bash, "-l", "-i"]
        let config = TerminalSurfaceConfig(
            command: bash, args: ["-l", "-i"], workingDirectory: home, environment: ["HOME": home.path],
            restartShell: argv)
        var machine = MachineFacts.thisMac(reported: nil)
        machine.home = home.path
        return try await connection.run(
            TerminalServer.request(
                running: bash, for: config, labels: ["owner": tag], on: machine,
                thisMac: ProcessInfo.processInfo.environment))
    }

    private func expectRecoveredBash(_ terminal: ServerTerminal) async throws {
        await waitUntil("a new shell", timeout: Self.serverTimeout) {
            (try? await self.connection.terminal(terminal.address).pid).map { $0 != terminal.pid } == true
        }
        let output = StreamLog()
        let attachment = try await connection.attach(
            terminal.address, columns: 80, rows: 24, onEvent: { output.record($0) })
        defer { attachment.detach() }
        attachment.write(Data("cd sub\r".utf8))

        await waitUntil("a prompt mark and the new folder", timeout: Self.serverTimeout) {
            output.text.contains("\u{1b}]133;A") && output.text.contains("/sub\u{07}")
        }
    }
}
