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

    @Test func aStartedSurfaceClosed_endsItsTerminal() async throws {
        let (surface, _) = try await served("exec sleep 300")
        await waitUntil("the surface to learn its terminal's address", timeout: Self.serverTimeout) {
            server?.address(of: surface) != nil
        }
        let address = try #require(server?.address(of: surface))

        surface.terminate(by: .agent)

        await awaitEnded(address, "the closed surface's terminal to end")
        #expect(try await connection.terminal(address).endedByUser == nil, "an agent's close never reads as the user's")
    }

    @Test func aStartedSurfaceAPersonClosed_endsItsTerminalAsTheUsersClose() async throws {
        let (surface, _) = try await served("exec sleep 300")
        await waitUntil("the surface to learn its terminal's address", timeout: Self.serverTimeout) {
            server?.address(of: surface) != nil
        }
        let address = try #require(server?.address(of: surface))

        surface.terminate(by: .user)

        await awaitEnded(address, "the closed surface's terminal to end")
        #expect(try await connection.terminal(address).endedByUser == .close)
    }

    @Test func aSurfaceAPersonClosedBeforeItsReattachLands_endsItsTerminalAsTheUsersClose() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)

        surface.terminate(by: .user)

        await awaitEnded(running.address, "the closed surface's terminal to end")
        #expect(try await connection.terminal(running.address).endedByUser == .close)
    }

    @Test func aSurfaceClosedBeforeItsReattachOrRunLands_endsItsTerminal_evenOnceQuitDetaches() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)

        surface.terminate(by: .agent)

        await awaitEnded(running.address, "the closed surface's terminal to end")

        let late = "late-\(tag)"
        let server = try #require(server)
        let closing = host.hold(GhosttySurface())
        server.start(closing, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]), labels: ["owner": late])
        closing.terminate(by: .agent)
        server.detachAll()
        await server.settleEnds(within: 30)

        let connection = connection
        let address = try #require(
            try await connection.terminals(labels: ["owner": late], includingFinished: true).first?.address)
        #expect(!server.isWithheld(address), "quit stopped waiting before its kill was answered")
        await awaitEnded(address, "the run its closed surface started to end once quit detached")
    }

    @Test func aSurfaceClosedWhileTheServerLinkIsDown_endsItsTerminalOnceTheLinkReturns() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)
        await waitUntil("the surface to show the terminal", timeout: Self.serverTimeout) {
            surface.isStarted
        }
        let link = StreamLog()
        let watch = try await connection.attach(running.address, columns: 80, rows: 24) { link.record($0) }
        defer { watch.detach() }
        let root = root
        let restart = Task { try await root.hc(["server", "restart"]) }
        await waitUntil("the server link to drop", timeout: .seconds(30)) { link.events.contains(.detached) }

        surface.terminate(by: .agent)

        let status = try await restart.value
        #expect(status == 0)
        await awaitEnded(
            running.address, "the closed surface's terminal to end once the link returns", timeout: .seconds(30))
    }
}
