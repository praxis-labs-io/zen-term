import AppKit
import AppLog
import ServerKit
import XCTest

@testable import TerminalKit

final class TerminalServerRelaunchLogTests: ServedSurfaceTestCase {
    private var logs: URL!
    private var previousSink: LogFileSink?

    override func setUp() async throws {
        try await super.setUp()
        logs = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-log-\(tag)", isDirectory: true)
        previousSink = Log.fileSink
        Log.fileSink = LogFileSink(directory: logs, fileName: "zen-term.log", maxBytes: 1 << 20, maxFiles: 1)
    }

    override func tearDown() async throws {
        Log.fileSink = previousSink
        try? FileManager.default.removeItem(at: logs)
        try await super.tearDown()
    }

    private func logged() -> [String] {
        Log.fileSink?.flush()
        let text = (try? String(contentsOf: logs.appendingPathComponent("zen-term.log"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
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
}
