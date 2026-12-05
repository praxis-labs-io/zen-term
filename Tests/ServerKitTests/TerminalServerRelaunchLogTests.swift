import AppKit
import AppLog
import ServerKit
import XCTest

@testable import TerminalKit

final class TerminalServerRelaunchLogTests: ServedSurfaceTestCase {
    private var logs: URL?
    private var previousSink: LogFileSink?

    override func setUp() async throws {
        try await super.setUp()
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent(
            "relaunch-log-\(tag)", isDirectory: true)
        self.logs = logs
        previousSink = Log.fileSink
        Log.fileSink = LogFileSink(directory: logs, fileName: "zen-term.log", maxBytes: 1 << 20, maxFiles: 1)
    }

    override func tearDown() async throws {
        if let logs {
            Log.fileSink = previousSink
            try? FileManager.default.removeItem(at: logs)
        }
        try await super.tearDown()
    }

    private func logged() -> [String] {
        Log.fileSink?.flush()
        let text = logs.flatMap { try? String(contentsOf: $0.appendingPathComponent("zen-term.log"), encoding: .utf8) }
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    @MainActor
    func test_aRelaunchLogsEachPanesOutcomeAndThenASummary() async throws {
        let live = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        let gone = try await connection.run(
            TerminalRunRequest(argv: ["/usr/bin/true"], cwd: root.scratch.path, labels: ["owner": tag]))
        var ended = false
        for _ in 0..<200 where !ended {
            ended = try await connection.terminal(gone.address).isLive == false
            if !ended { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        XCTAssertTrue(ended, "the short terminal never ended")
        let server = root.terminalServer()
        self.server = server
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        server.reattach(
            mountedSurface(delegate: nil), to: live.address, config,
            labels: [TerminalServer.paneLabel: "41", "owner": tag])
        server.reattach(
            mountedSurface(delegate: nil), to: gone.address, config,
            labels: [TerminalServer.paneLabel: "42", "owner": tag])

        let summarized = await waitFor {
            self.logged().contains { $0.contains("relaunch: 1 reattached, 1 started fresh") }
        }
        let lines = logged()
        XCTAssertTrue(summarized, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 41 reattached: \(live.address)") })
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 42 started fresh:") })
        XCTAssertTrue(
            lines.contains { $0.contains("relaunch: 1 reattached, 1 started fresh, 0 ran directly, 0 failed") })
        XCTAssertTrue(lines.contains { $0.contains("pane 41 attached \(live.address) at ") && $0.contains(" ms") })
        XCTAssertTrue(lines.contains { $0.contains("[server]") && $0.contains(" reached, version ") })
    }
}
