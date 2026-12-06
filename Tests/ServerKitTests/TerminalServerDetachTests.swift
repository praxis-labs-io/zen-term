import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// Detaching a surface leaves its terminal running when the surface closes, and a closed surface beside it still ends
// its own: that one is the sentinel that the detached close had its chance to end the terminal.
final class TerminalServerDetachTests: ServerTestCase {
    private var server: TerminalServer?
    private var surfaces: [GhosttySurface] = []

    override func tearDown() async throws {
        await MainActor.run {
            server?.detachAll()
            server = nil
            for surface in surfaces { surface.terminate() }
            surfaces = []
        }
        try await super.tearDown()
    }

    private func sleeper() async throws -> ServerTerminal {
        try await connection.run(TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path))
    }

    @MainActor
    private func reattached(to terminal: ServerTerminal, on server: TerminalServer) -> GhosttySurface {
        _ = NSApplication.shared
        let surface = GhosttySurface()
        surfaces.append(surface)
        server.reattach(
            surface, to: terminal.address, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]), labels: [:])
        return surface
    }

    private func isLive(_ address: String) async throws -> Bool {
        try await connection.terminal(address).isLive
    }

    private func ended(_ address: String) async -> Bool {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let live = try? await isLive(address), !live { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    // Holds the link as an attach still in flight does, so the detached surface's close reaches the server.
    @MainActor
    func test_aDetachedSurfaceClosed_leavesItsTerminalRunning_whileAnotherClosedSurfaceEndsItsOwn() async throws {
        let server = root.terminalServer()
        self.server = server
        let kept = try await sleeper()
        let closed = try await sleeper()
        let detached = reattached(to: kept, on: server)
        let sentinel = reattached(to: closed, on: server)
        await eventually("both surfaces to show their terminals") { detached.isStarted && sentinel.isStarted }
        let link = try XCTUnwrap(server.linkForTesting(of: detached))

        server.detach([detached])
        detached.terminate()
        sentinel.terminate()
        withExtendedLifetime(link) {}

        let sentinelEnded = await ended(closed.address)
        XCTAssertTrue(sentinelEnded, "the surface that was not detached kept its terminal running")
        let keptLive = try await isLive(kept.address)
        XCTAssertTrue(keptLive, "closing the detached surface ended its terminal")
        XCTAssertFalse(server.serves(detached))
    }

    @MainActor
    func test_aSurfaceDetachedBeforeItsReattachLands_leavesItsTerminalRunning() async throws {
        let server = root.terminalServer()
        self.server = server
        let kept = try await sleeper()
        let closed = try await sleeper()
        let detached = reattached(to: kept, on: server)
        let sentinel = reattached(to: closed, on: server)

        server.detach([detached])
        detached.terminate()
        sentinel.terminate()

        let sentinelEnded = await ended(closed.address)
        XCTAssertTrue(sentinelEnded, "the surface that was not detached kept its terminal running")
        let keptLive = try await isLive(kept.address)
        XCTAssertTrue(keptLive, "the detached surface's late reattach ended its terminal")
    }
}
