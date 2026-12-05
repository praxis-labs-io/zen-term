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

    private func holder() async throws -> pid_t {
        let process = root.hcProcess(["server", "status", "--json"])
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let status = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let holder = try XCTUnwrap(status["holder"] as? [String: Any])
        return pid_t(try XCTUnwrap(holder["pid"] as? NSNumber).int32Value)
    }

    private func ended(_ address: String) async throws -> ServerTerminal {
        for _ in 0..<200 {
            let record = try await connection.terminal(address)
            if !record.isLive { return record }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return try await connection.terminal(address)
    }

    @MainActor
    func test_aRelaunchReattachesARunningTerminal_closesAnExitedOne_andStartsALostOrUnknownOneFresh() async throws {
        let lost = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        kill(try await holder(), SIGKILL)
        let lostRecord = try await ended(lost.address)
        XCTAssertEqual(lostRecord.reason, "holder_lost")
        let live = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        let exited = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "echo LEFT-$((40 + 2))"], cwd: root.scratch.path, labels: ["owner": tag]))
        let exitedRecord = try await ended(exited.address)
        XCTAssertEqual(exitedRecord.reason, "exited")
        let server = root.terminalServer()
        self.server = server
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)
        let recorders = (0..<4).map { _ in LinkStateRecorder() }
        let surfaces = recorders.map { mountedSurface(delegate: $0) }

        let addresses = [live.address, exited.address, lost.address, "t9zz"]
        for (index, address) in addresses.enumerated() {
            server.reattach(
                surfaces[index], to: address, config, labels: [TerminalServer.paneLabel: "\(41 + index)", "owner": tag])
        }

        let summary = "relaunch: 1 reattached, 2 started fresh, 0 ran directly, 1 closed, 0 failed"
        let summarized = await waitFor { self.logged().contains { $0.contains(summary) } }
        let lines = logged()
        XCTAssertTrue(summarized, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 41 reattached: \(live.address)") })
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 42 closed:") })
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 43 started fresh:") })
        XCTAssertTrue(lines.contains { $0.contains("relaunch: pane 44 started fresh:") })
        XCTAssertTrue(lines.contains { $0.contains("pane 41 attached \(live.address) at ") && $0.contains(" ms") })
        XCTAssertTrue(lines.contains { $0.contains("[server]") && $0.contains(" reached, version ") })
        let closed = await waitFor { recorders[1].exited }
        XCTAssertTrue(closed, "the pane of an exited program stayed open")
        let left = try XCTUnwrap(surfaces[1].grid)
        XCTAssertTrue(screen(left).contains("LEFT-42"), screen(left).joined(separator: "\n"))
        XCTAssertEqual(recorders.map(\.exited), [false, true, false, false])
        XCTAssertNotNil(server.address(of: surfaces[2]))
        XCTAssertNotEqual(server.address(of: surfaces[2]), lost.address)
        XCTAssertNotNil(server.address(of: surfaces[3]))
    }

    @MainActor
    func test_aRestoredPaneWhoseTerminalWasLost_startsFreshOnceAnUnreachableServerAnswers() async throws {
        let lost = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
        kill(try await holder(), SIGKILL)
        let record = try await ended(lost.address)
        XCTAssertEqual(record.reason, "holder_lost")

        try await assertStartsFresh(reattachingTo: lost.address)
    }

    @MainActor
    func test_aRestoredPaneWhoseProgramExited_closesOnceAnUnreachableServerAnswers() async throws {
        let exited = try await connection.run(
            TerminalRunRequest(argv: ["/usr/bin/true"], cwd: root.scratch.path, labels: ["owner": tag]))
        let record = try await ended(exited.address)
        XCTAssertEqual(record.reason, "exited")
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch)

        let pane = try await relaunchedOnceAnUnreachableServerAnswers(reattachingTo: exited.address, config)

        XCTAssertTrue(pane.exited, pane.lines.joined(separator: "\n"))
        XCTAssertNil(pane.address)
        XCTAssertTrue(
            pane.lines.contains { $0.contains("relaunch: pane 9 closed: \(exited.address) ended before it attached") },
            pane.lines.joined(separator: "\n"))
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
