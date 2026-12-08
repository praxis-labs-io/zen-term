import AppKit
import ServerTestSupport
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// Panes whose programs the server loses with its holder, as a reboot loses them.
final class TerminalServerKeepTests: ServedSurfaceTestCase {
    private let recorder = LinkStateRecorder()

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
        await waitUntil("the surface to start", timeout: Self.serverTimeout) {
            surface.surfacePtr != nil && server.address(of: surface) != nil
        }
        return (surface, try XCTUnwrap(surface.grid), try XCTUnwrap(server.address(of: surface)))
    }

    @MainActor
    func test_aPaneLostWithItsHolder_staysAtItsAddressAndShowsTheNewShell() async throws {
        try setShell(#"["/bin/sh"]"#)
        let (surface, grid, address) = try await pane(
            "/bin/sh", ["-c", "echo STARTED-$((40 + 2)); exec sleep 300"], in: root.scratch)
        let ran = await awaitLine(grid) { $0.contains("STARTED-42") }
        XCTAssertNotNil(ran)

        try await loseProgram(of: address)
        await waitUntil("the pane to show the new shell", timeout: Self.serverTimeout) {
            self.recorder.states.contains(.reconnecting) && surface.linkState == .connected
        }
        _ = try await root.hc(["send", address, "echo BACK-$((20 + 22))"])
        let answered = await awaitLine(grid) { $0.contains("BACK-42") }

        XCTAssertNotNil(answered, screen(grid).joined(separator: "\n"))
        XCTAssertFalse(recorder.exited, "the pane ended with its lost program")
        XCTAssertEqual(server?.address(of: surface), address)
    }

    @MainActor
    func test_aRelaunchedPaneWaitsForItsKeptTerminalsNewShell() async throws {
        let kept = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag], keep: true))
        try setShell("[]")
        try await loseProgram(of: kept.address)
        let server = root.terminalServer()
        server.attachRetryDelays = Array(repeating: 0.01, count: 5)
        self.server = server
        let surface = mountedSurface(delegate: recorder)

        server.reattach(
            surface, to: kept.address, TerminalSurfaceConfig(command: "/bin/sh", workingDirectory: root.scratch),
            labels: [TerminalServer.paneLabel: "7", "owner": tag])
        let pastTheRetries = server.attachRetryDelays.count + 2
        await waitUntil("the pane to keep attaching to a terminal the server still keeps", timeout: Self.serverTimeout)
        {
            (server.linkForTesting(of: surface)?.attemptsForTesting ?? 0) >= pastTheRetries
                && surface.linkState == .reconnecting
        }
        XCTAssertFalse(recorder.exited, "the pane gave up on a terminal the server still keeps")
        XCTAssertEqual(server.address(of: surface), kept.address)

        try setShell(#"["/bin/sh"]"#)
        await waitUntil("the pane to attach to the new shell", timeout: Self.serverTimeout) {
            surface.linkState == .connected
        }
        _ = try await root.hc(["send", kept.address, "echo BACK-$((20 + 22))"])
        let grid = try XCTUnwrap(surface.grid)
        let answered = await awaitLine(grid) { $0.contains("BACK-42") }
        XCTAssertNotNil(answered, screen(grid).joined(separator: "\n"))
        XCTAssertFalse(recorder.exited)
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

        await waitUntil("the pane to run directly", timeout: Self.serverTimeout) { self.recorder.states == [.direct] }
        await waitUntil("the run the server gave up on to end", timeout: Self.serverTimeout) {
            self.endedTerminalOwners().contains(self.tag)
        }
        let left = try await server.liveTerminals()
        XCTAssertEqual(left.map(\.address), [], "a terminal no pane shows kept running")
    }

    private func endedTerminalOwners() -> [String] {
        guard let data = try? terminalsFile().data(using: .utf8),
            let registry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let terminals = registry["terminals"] as? [String: [String: Any]]
        else { return [] }
        return terminals.values.filter { $0["reason"] as? String == "killed" }.compactMap {
            ($0["labels"] as? [String: String])?["owner"]
        }
    }
}
