import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane's surface closing ends its server terminal, however far its link got.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerEndTests: ServedSurfaceSuite {
    private func sleeper() async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
    }

    private func reattached(to terminal: ServerTerminal) -> GhosttySurface {
        _ = NSApplication.shared
        let server = terminalServer()
        let surface = host.hold(GhosttySurface())
        server.reattach(
            surface, to: terminal.address, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]), labels: [:])
        return surface
    }

    private func awaitEnded(
        _ address: String, _ what: String, timeout: Duration = ServedSurfaceSuite.serverTimeout,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let connection = connection
        await waitUntil(what, timeout: timeout, sourceLocation: sourceLocation) {
            (try? await connection.terminal(address))?.isLive == false
        }
    }

    @Test func aSurfaceAPersonClosedBeforeItsReattachLands_endsItsTerminalAsTheUsersClose() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)

        surface.terminate(by: .user)

        await awaitEnded(running.address, "the closed surface's terminal to end")
        #expect(try await connection.terminal(running.address).endedByUser == .close)
    }
}
