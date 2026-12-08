import AppKit
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// Quit's order on a served pane: detach every surface, tear the surfaces down, then sweep the shell sessions.
@MainActor
@Suite(
    .serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)), .testServer
)
struct TerminalServerQuitTests {
    private static let serverTimeout: Duration = .seconds(20)

    @Test func quitLeavesAServedTerminalRunning_andTheSessionSweepNeverReachesIt() async throws {
        let root = try #require(TestServerRoot.current)
        let connection = ServerConnection(endpoint: root.endpoint)
        defer { connection.close() }
        try await connection.connect()
        let started = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path))
        let pid = try #require(started.pid)
        let server = root.terminalServer()
        _ = NSApplication.shared
        let surface = GhosttySurface()
        server.reattach(
            surface, to: started.address, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]), labels: [:])
        await waitUntil("the surface to show its terminal", timeout: Self.serverTimeout) { surface.isStarted }

        server.detachAll()
        surface.terminate()
        await withCheckedContinuation { swept in
            ShellSessionReaper.shared.drainForQuit(timeout: ShellSessionReaper.quitSweepBudget) { swept.resume() }
        }

        #expect(try await connection.terminal(started.address).isLive, "quit ended the terminal")
        #expect(kill(pid_t(pid), 0) == 0, "the terminal's program is gone")
    }
}
