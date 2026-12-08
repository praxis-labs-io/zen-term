import AppKit
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A pane's surface closing ends its server terminal, however far its link got.
final class TerminalServerEndTests: ServedSurfaceTestCase {
    private func sleeper() async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, labels: ["owner": tag]))
    }

    @MainActor
    private func reattached(to terminal: ServerTerminal) -> GhosttySurface {
        _ = NSApplication.shared
        let server = root.terminalServer()
        self.server = server
        let surface = GhosttySurface()
        surfaces.append(surface)
        server.reattach(
            surface, to: terminal.address, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]), labels: [:])
        return surface
    }

    private func awaitEnded(
        _ address: String, _ what: String, timeout: Duration = ServerTestCase.serverTimeout,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        await waitUntil(what, timeout: timeout, file: file, line: line) {
            (try? await self.connection.terminal(address))?.isLive == false
        }
    }

    @MainActor
    func test_aStartedSurfaceClosed_endsItsTerminal() async throws {
        let (surface, _) = try await served("exec sleep 300")
        await waitUntil("the surface to learn its terminal's address", timeout: Self.serverTimeout) {
            self.server?.address(of: surface) != nil
        }
        let address = try XCTUnwrap(server?.address(of: surface))

        surface.terminate()

        await awaitEnded(address, "the closed surface's terminal to end")
    }

    @MainActor
    func test_aSurfaceClosedBeforeItsReattachLands_endsItsTerminal() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)

        surface.terminate()

        await awaitEnded(running.address, "the closed surface's terminal to end")
    }

    @MainActor
    func test_aSurfaceClosedWhileTheServerLinkIsDown_endsItsTerminalOnceTheLinkReturns() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)
        await waitUntil("the surface to show the terminal", timeout: Self.serverTimeout) { surface.isStarted }
        let link = StreamLog()
        let watch = try await connection.attach(running.address, columns: 80, rows: 24) { link.record($0) }
        defer { watch.detach() }
        let root = root!
        let restart = Task { try await root.hc(["server", "restart"]) }
        await waitUntil("the server link to drop", timeout: .seconds(30)) { link.events.contains(.detached) }

        surface.terminate()

        let status = try await restart.value
        XCTAssertEqual(status, 0)
        await awaitEnded(
            running.address, "the closed surface's terminal to end once the link returns", timeout: .seconds(30))
    }
}
