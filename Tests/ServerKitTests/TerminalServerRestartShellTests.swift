import ServerTestSupport
import XCTest
import os

@testable import ServerKit
@testable import TerminalKit

// A shell pane lost with its holder comes back in the shell the app asked for, over the server's own.
final class TerminalServerRestartShellTests: ServerTestCase {
    private static let labels = ["owner": "zen-1079-tests"]

    // ghostty's bash integration needs a bash newer than macOS's /bin/bash 3.2, which ShellIntegrationLaunch skips.
    private static let modernBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    @MainActor
    private func run(_ config: TerminalSurfaceConfig, inherited: [String: String]) async throws -> ServerTerminal {
        let request = try XCTUnwrap(TerminalServer.request(for: config, labels: Self.labels, inherited: inherited))
        return try await connection.run(request)
    }

    private func pid(of address: String) -> Int? {
        ((try? root.hcJSON(["get", address]))?["pid"] as? NSNumber)?.intValue
    }

    private func lines(of file: URL) -> [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func test_aLostShellPane_comesBackInItsOwnShellWithItsArguments() async throws {
        try setShell(#"["/bin/sh"]"#)
        let starts = root.scratch.appendingPathComponent("starts")
        let argv = ["/bin/sh", "-c", #"echo "$1" >> "$0"; exec /bin/sh"#, starts.path, "named-arg"]
        let config = TerminalSurfaceConfig(
            command: argv[0], args: Array(argv.dropFirst()), workingDirectory: root.scratch, restartShell: argv)
        let terminal = try await run(config, inherited: ProcessInfo.processInfo.environment)
        await eventually("the pane's shell to start") { self.lines(of: starts) == ["named-arg"] }

        try await loseProgram(of: terminal.address)

        await eventually("the shell to come back with its arguments") {
            self.lines(of: starts) == ["named-arg", "named-arg"]
        }
    }

    func test_aLostBashPane_comesBackWithPromptMarksAndFolderReports() async throws {
        guard let bash = Self.modernBash else {
            throw XCTSkip(
                "no bash 4 or newer at /opt/homebrew/bin/bash or /usr/local/bin/bash, "
                    + "so the bash integration cannot run")
        }
        try setShell(#"["/bin/sh"]"#)
        let home = root.scratch.appendingPathComponent("home")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let argv = [bash, "-l", "-i"]
        let config = TerminalSurfaceConfig(
            command: bash, args: ["-l", "-i"], workingDirectory: home, environment: ["HOME": home.path],
            restartShell: argv)
        let inherited = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { $1 }
        let terminal = try await run(config, inherited: inherited)
        let old = pid(of: terminal.address)

        try await loseProgram(of: terminal.address)
        await eventually("a new shell") { self.pid(of: terminal.address).map { $0 != old } == true }
        let output = OutputLog()
        let attachment = try await connection.attach(terminal.address, columns: 80, rows: 24) { event in
            if case .output(let bytes) = event { output.append(bytes) }
        }
        defer { attachment.detach() }
        attachment.write(Data("cd sub\r".utf8))

        await eventually("a prompt mark and the new folder") {
            output.text.contains("\u{1b}]133;A") && output.text.contains("/sub\u{07}")
        }
    }
}

private final class OutputLog: Sendable {
    private let bytes = OSAllocatedUnfairLock(initialState: Data())

    func append(_ data: Data) { bytes.withLock { $0.append(data) } }

    var text: String { bytes.withLock { String(decoding: $0, as: UTF8.self) } }
}
