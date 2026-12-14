import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A shell pane lost with its holder comes back in the shell the app asked for, over the server's own.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class TerminalServerRestartShellTests: ServerSuite {
    private static let labels = ["owner": "zen-1079-tests"]

    // ghostty's bash integration needs a bash newer than macOS's /bin/bash 3.2, which ShellIntegrationLaunch skips.
    nonisolated private static let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    private func run(_ config: TerminalSurfaceConfig, home: String = NSHomeDirectory()) async throws -> ServerTerminal {
        var machine = MachineFacts.thisMac(reported: nil)
        machine.home = home
        let command = try #require(config.command)
        let request = TerminalServer.request(
            running: command, for: config, labels: Self.labels, on: machine,
            thisMac: ProcessInfo.processInfo.environment)
        return try await connection.run(request)
    }

    private func pid(of address: String) -> Int? {
        ((try? root.hcJSON(["get", address]))?["pid"] as? NSNumber)?.intValue
    }

    @Test(
        .enabled(
            if: TerminalServerRestartShellTests.modernBash != nil,
            "no bash 4 or newer at /opt/homebrew/bin/bash or /usr/local/bin/bash, so the bash integration cannot run"))
    func aLostBashPane_comesBackWithPromptMarksAndFolderReports() async throws {
        let bash = try #require(Self.modernBash)
        try root.setShell(#"["/bin/sh"]"#)
        let home = root.scratch.appendingPathComponent("home")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let argv = [bash, "-l", "-i"]
        let config = TerminalSurfaceConfig(
            command: bash, args: ["-l", "-i"], workingDirectory: home, environment: ["HOME": home.path],
            restartShell: argv)
        let terminal = try await run(config, home: home.path)
        let old = pid(of: terminal.address)

        try await loseProgram(of: terminal.address)
        await waitUntil("a new shell", timeout: Self.serverTimeout) {
            self.pid(of: terminal.address).map { $0 != old } == true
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
