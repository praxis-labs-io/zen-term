import AppKit
import AppLog
import ServerKit
import ServerTestSupport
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

    @MainActor
    func test_aRestoredPaneWhoseTerminalFinished_startsFreshOnceAnUnreachableServerAnswers() async throws {
        let gone = try await connection.run(
            TerminalRunRequest(argv: ["/usr/bin/true"], cwd: root.scratch.path, labels: ["owner": tag]))
        var ended = false
        for _ in 0..<200 where !ended {
            ended = try await connection.terminal(gone.address).isLive == false
            if !ended { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        XCTAssertTrue(ended, "the short terminal never ended")

        try await assertStartsFresh(reattachingTo: gone.address)
    }

    @MainActor
    func test_aRestoredPaneWhoseTerminalIsUnknown_startsFreshOnceAnUnreachableServerAnswers() async throws {
        try await assertStartsFresh(reattachingTo: "t9zzzz")
    }

    @MainActor
    func test_aRestoredPaneWhoseFreshTerminalCannotSpawn_endsAndLogsWhy() async throws {
        let missing = root.scratch.appendingPathComponent("missing")
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: missing)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: "t9zzzz", config)

        XCTAssertTrue(pane.exited, pane.lines.joined(separator: "\n"))
        XCTAssertNil(pane.address)
        XCTAssertTrue(
            pane.lines.contains {
                $0.contains("relaunch: pane 9 failed: no fresh terminal started in place of t9zzzz")
            }, pane.lines.joined(separator: "\n"))
    }

    @MainActor
    func test_aRestoredPaneWhoseFreshRunAlreadyStarted_showsThatTerminalAndRunsNoSecond() async throws {
        let labels = [TerminalServer.paneLabel: "9", "owner": tag]
        let stranded = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: labels))
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: "t9zzzz", config)

        XCTAssertEqual(pane.address, stranded.address, pane.lines.joined(separator: "\n"))
        let live = try await connection.terminals(labels: labels).filter(\.isLive)
        XCTAssertEqual(live.map(\.address), [stranded.address])
    }

    @MainActor
    private func assertStartsFresh(
        reattachingTo address: String, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: address, config)

        let log = pane.lines.joined(separator: "\n")
        XCTAssertFalse(pane.exited, "the restored pane ended instead of starting fresh", file: file, line: line)
        XCTAssertEqual(pane.state, .connected, file: file, line: line)
        let started = try XCTUnwrap(pane.address, "the pane shows no terminal", file: file, line: line)
        XCTAssertNotEqual(started, address, file: file, line: line)
        let isLive = try await connection.terminal(started).isLive
        XCTAssertTrue(isLive, "\(started) is not running", file: file, line: line)
        XCTAssertTrue(
            pane.lines.contains { $0.contains("relaunch: pane 9 started fresh: \(started)") }, log, file: file,
            line: line)
    }

    private struct RelaunchedPane {
        var exited: Bool
        var state: TerminalLinkState?
        var address: String?
        var lines: [String]
    }

    // The server's executable fails until `reachable` exists, so the relaunch lookup ends in a link error.
    @MainActor
    private func relaunchedOnceAnUnreachableServerAnswers(
        reattachingTo address: String, _ config: TerminalSurfaceConfig
    ) async throws -> RelaunchedPane {
        let reachable = root.url.appendingPathComponent("reachable")
        let executable = root.url.appendingPathComponent("unreachable-hc")
        let script = """
            #!/bin/sh
            [ -f '\(reachable.path)' ] || exit 1
            exec '\(TestServerRoot.executable.path)' "$@"

            """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let server = TerminalServer(
            executable: executable, session: root.endpoint.session, environment: root.endpoint.environment)
        self.server = server
        let recorder = LinkStateRecorder()
        let surface = mountedSurface(delegate: recorder)

        server.reattach(surface, to: address, config, labels: [TerminalServer.paneLabel: "9", "owner": tag])
        let reconnecting = await waitFor(10) { recorder.states.last == .reconnecting }
        XCTAssertTrue(reconnecting, "the lookup never failed on the link: \(recorder.states)")
        server.linkForTesting(of: surface)?.surfaceWrote(Data("typed-for-the-gone-terminal\r".utf8))
        FileManager.default.createFile(atPath: reachable.path, contents: Data())

        let settled = await waitFor {
            recorder.exited
                || (recorder.states.last == .connected && self.logged().contains { $0.contains("relaunch: pane 9 ") })
        }
        let typedReachedTheFreshTerminal = await waitFor(1) {
            surface.grid.map { self.screen($0).contains { $0.contains("typed-for-the-gone-terminal") } } ?? false
        }
        XCTAssertFalse(typedReachedTheFreshTerminal, "input typed for the gone terminal reached the fresh one")
        let pane = RelaunchedPane(
            exited: recorder.exited, state: recorder.states.last, address: server.address(of: surface),
            lines: logged())
        server.close()
        XCTAssertTrue(settled, pane.lines.joined(separator: "\n"))
        return pane
    }
}
