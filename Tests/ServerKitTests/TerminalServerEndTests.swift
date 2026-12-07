import AppKit
import XCTest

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

    private func ended(_ address: String, timeout: TimeInterval = 20) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let terminal = try? await connection.terminal(address), !terminal.isLive { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    @MainActor
    func test_aStartedSurfaceClosed_endsItsTerminal() async throws {
        let (surface, _) = try await served("exec sleep 300")
        let known = await waitFor { self.server?.address(of: surface) != nil }
        XCTAssertTrue(known, "the surface never learned its terminal's address")
        let address = try XCTUnwrap(server?.address(of: surface))

        surface.terminate()

        let gone = await ended(address)
        XCTAssertTrue(gone, "the closed surface's terminal kept running")
    }

    @MainActor
    func test_aSurfaceClosedBeforeItsReattachLands_endsItsTerminal() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)

        surface.terminate()

        let gone = await ended(running.address)
        XCTAssertTrue(gone, "the closed surface's terminal kept running")
    }

    @MainActor
    func test_aSurfaceClosedWhileTheServerLinkIsDown_endsItsTerminalOnceTheLinkReturns() async throws {
        let running = try await sleeper()
        let surface = reattached(to: running)
        let shown = await waitFor { surface.isStarted }
        XCTAssertTrue(shown, "the surface never showed the terminal")
        let root = root!
        let restart = Task { try await root.hc(["server", "restart"]) }
        let dropped = await linkDrops(running.address)
        XCTAssertTrue(dropped, "the server link never dropped")

        surface.terminate()

        let status = try await restart.value
        XCTAssertEqual(status, 0)
        let gone = await ended(running.address, timeout: 30)
        XCTAssertTrue(gone, "the closed surface's terminal outlived the link's return")
    }

    private func linkDrops(_ address: String) async -> Bool {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            do {
                _ = try await connection.terminal(address)
            } catch ServerError.disconnected {
                return true
            } catch {}
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
