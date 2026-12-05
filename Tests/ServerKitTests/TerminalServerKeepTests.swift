import AppKit
import ServerTestSupport
import XCTest

@testable import ServerKit
@testable import TerminalKit

// Panes whose programs the server loses with its holder, as a reboot loses them.
final class TerminalServerKeepTests: ServedSurfaceTestCase {
    private let recorder = LinkStateRecorder()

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

    private func setShell(_ shell: String) throws {
        let folder = root.url.appendingPathComponent("c/zenterm-server")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("shell = \(shell)\n".utf8).write(to: folder.appendingPathComponent("config.toml"))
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

    private func loseProgram(of address: String) async throws {
        kill(try await holder(), SIGKILL)
        await eventually("\(address) to lose its program") {
            (try? self.terminalsFile().contains("holder_lost")) == true
        }
    }

    private func terminalsFile() throws -> String {
        let sessions = root.url.appendingPathComponent("s/zenterm-server")
        let session = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: sessions.path).first)
        return try String(
            contentsOf: sessions.appendingPathComponent(session).appendingPathComponent("terminals.json"),
            encoding: .utf8)
    }

    @MainActor
    private func pane(_ command: String, _ args: [String], in folder: URL, environment: [String: String] = [:])
        async throws -> (GhosttySurface, TerminalGrid, String)
    {
        let server = root.terminalServer()
        self.server = server
        let surface = mountedSurface(delegate: recorder)
        server.start(
            surface,
            TerminalSurfaceConfig(command: command, args: args, workingDirectory: folder, environment: environment),
            labels: [TerminalServer.paneLabel: "7", "owner": tag])
        let started = await waitFor { surface.surfacePtr != nil && server.address(of: surface) != nil }
        try XCTSkipIf(!started, "the surface never started")
        return (surface, try XCTUnwrap(surface.grid), try XCTUnwrap(server.address(of: surface)))
    }

    @MainActor
    func test_aPaneLostWithItsHolder_getsAShellInItsFolder_andItsProgramDoesNotRerun() async throws {
        try setShell(#"["/bin/sh"]"#)
        let folder = root.scratch.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let runs = root.scratch.appendingPathComponent("runs")
        let (surface, grid, address) = try await pane(
            "/bin/sh", ["-c", "echo run >> '\(runs.path)'; echo STARTED-$((40 + 2)); exec sleep 300"], in: folder)
        let ran = await awaitLine(grid) { $0.contains("STARTED-42") }
        XCTAssertNotNil(ran)

        try await loseProgram(of: address)
        var answered = false
        for _ in 0..<60 where !answered {
            _ = try? await root.hc(["send", address, "echo IN-$(pwd)-$((20 + 22))"])
            answered = await waitFor(0.5) { self.screen(grid).contains { $0.contains("-42") && $0.contains("IN-") } }
        }

        let line = screen(grid).last { $0.contains("IN-") && $0.contains("-42") }
        XCTAssertEqual(line, "IN-\(folder.path)-42", screen(grid).joined(separator: "\n"))
        XCTAssertFalse(recorder.exited, "the pane ended with its lost program")
        XCTAssertEqual(server?.address(of: surface), address)
        XCTAssertEqual(try String(contentsOf: runs, encoding: .utf8), "run\n", "the plain program ran again")
    }

    @MainActor
    func test_aProgramThatReportedAResumeCommand_isResumedInItsPane() async throws {
        try setShell(#"["/bin/sh"]"#)
        let script = root.scratch.appendingPathComponent("reporter")
        try Data(Self.reporter.utf8).write(to: script)
        let proof = root.scratch.appendingPathComponent("proof")
        let (surface, grid, address) = try await pane(
            "/bin/sh", [script.path, "first"], in: root.scratch, environment: ["KEEP_TEST_PROOF": proof.path])
        let reported = await awaitLine(grid) { $0.contains("REPORTED-42") }
        XCTAssertNotNil(reported)
        await eventually("the server to save the resume command") {
            (try? self.terminalsFile().contains("two words")) == true
        }

        try await loseProgram(of: address)

        let resumed = await awaitLine(grid) { $0.contains("RESUMED-42") }
        XCTAssertNotNil(resumed, screen(grid).joined(separator: "\n"))
        XCTAssertEqual(try? String(contentsOf: proof, encoding: .utf8), "two words\n")
        XCTAssertFalse(recorder.exited, "the pane ended with its lost program")
        XCTAssertEqual(server?.address(of: surface), address)
    }

    // Longer than every attach retry delay summed, the budget a refusal that is not waited out gets.
    private static let pastTheAttachRetries: TimeInterval = 10

    @MainActor
    func test_aRelaunchedPaneWaitsForItsKeptTerminalsNewShell() async throws {
        let kept = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag], keep: true))
        try setShell("[]")
        try await loseProgram(of: kept.address)
        let server = root.terminalServer()
        self.server = server
        let surface = mountedSurface(delegate: recorder)

        server.reattach(
            surface, to: kept.address, TerminalSurfaceConfig(command: "/bin/sh", workingDirectory: root.scratch),
            labels: [TerminalServer.paneLabel: "7", "owner": tag])
        try await Task.sleep(nanoseconds: UInt64(Self.pastTheAttachRetries * 1_000_000_000))
        XCTAssertFalse(recorder.exited, "the pane gave up on a terminal the server still keeps")
        XCTAssertEqual(server.address(of: surface), kept.address)

        try setShell(#"["/bin/sh"]"#)
        let grid = try XCTUnwrap(surface.grid)
        var answered = false
        for _ in 0..<60 where !answered {
            _ = try? await root.hc(["send", kept.address, "echo BACK-$((20 + 22))"])
            answered = await waitFor(0.5) { self.screen(grid).contains { $0.contains("BACK-42") } }
        }
        XCTAssertTrue(answered, screen(grid).joined(separator: "\n"))
        XCTAssertFalse(recorder.exited)
        XCTAssertEqual(surface.linkState, .connected)
    }

    @MainActor
    func test_aKeptRunTheServerGaveUpOn_isEndedOnceItsPaneRunsDirectly() async throws {
        await endServer()
        root = try TestServerRoot()
        var environment = root.endpoint.environment
        environment["HC_SPAWN_MS"] = "0"
        let server = TerminalServer(
            executable: root.endpoint.executable, session: root.endpoint.session, environment: environment)
        self.server = server
        defer { server.close() }
        let surface = mountedSurface(delegate: recorder)

        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"], workingDirectory: root.scratch),
            labels: [TerminalServer.paneLabel: "7", "owner": tag])

        let direct = await waitFor { self.recorder.states == [.direct] }
        XCTAssertTrue(direct, "\(recorder.states)")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let left = try await server.liveTerminals()
        XCTAssertEqual(left.map(\.address), [], "a terminal no pane shows kept running")
    }
}
