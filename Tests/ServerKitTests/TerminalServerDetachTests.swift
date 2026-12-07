import AppKit
import Foundation
import ServerTestSupport
import Testing

@testable import ServerKit
@testable import TerminalKit

// A closed surface that was not detached ends its terminal: the sentinel that the detached close had its chance.
@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerDetachTests {
    @MainActor
    private struct Session {
        let root: TestServerRoot
        let connection: ServerConnection
        let server: TerminalServer

        func sleeper() async throws -> ServerTerminal {
            try await connection.run(TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path))
        }

        func reattached(to terminal: ServerTerminal) -> GhosttySurface {
            _ = NSApplication.shared
            let surface = GhosttySurface()
            server.reattach(
                surface, to: terminal.address, TerminalSurfaceConfig(command: "/bin/sleep", args: ["300"]),
                labels: [:])
            return surface
        }

        func isLive(_ address: String) async throws -> Bool {
            try await connection.terminal(address).isLive
        }

        func ended(_ address: String) async -> Bool {
            await TerminalServerDetachTests.within(20) { (try? await isLive(address)) == false }
        }
    }

    private static func within(_ timeout: TimeInterval, _ done: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await done() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await done()
    }

    private func withSession(_ body: (Session) async throws -> [GhosttySurface]) async throws {
        let root = try TestServerRoot()
        let connection = ServerConnection(endpoint: root.endpoint)
        try await connection.connect()
        let session = Session(root: root, connection: connection, server: root.terminalServer())
        let surfaces: [GhosttySurface]
        do {
            surfaces = try await body(session)
        } catch {
            connection.close()
            root.end()
            throw error
        }
        for surface in surfaces { surface.terminate() }
        connection.close()
        root.end()
    }

    // Holds the link as an attach still in flight does, so the detached surface's close reaches the server.
    @Test func aDetachedSurfaceClosed_leavesItsTerminalRunning_whileAnotherClosedSurfaceEndsItsOwn() async throws {
        try await withSession { session in
            let kept = try await session.sleeper()
            let closed = try await session.sleeper()
            let detached = session.reattached(to: kept)
            let sentinel = session.reattached(to: closed)
            let shown = await Self.within(20) { detached.isStarted && sentinel.isStarted }
            try #require(shown, "the surfaces never showed their terminals")
            let link = try #require(session.server.linkForTesting(of: detached))

            session.server.detach([detached])
            detached.terminate()
            sentinel.terminate()
            withExtendedLifetime(link) {}

            #expect(await session.ended(closed.address), "the surface that was not detached kept its terminal running")
            #expect(try await session.isLive(kept.address), "closing the detached surface ended its terminal")
            #expect(!session.server.serves(detached))
            return [detached, sentinel]
        }
    }

    // One connection answers in order, so the detached surface's late reattach lands before the sentinel's does.
    @Test func aSurfaceDetachedBeforeItsReattachLands_leavesItsTerminalRunning() async throws {
        try await withSession { session in
            let kept = try await session.sleeper()
            let closed = try await session.sleeper()
            let detached = session.reattached(to: kept)
            session.server.detach([detached])
            detached.terminate()

            let sentinel = session.reattached(to: closed)
            sentinel.terminate()

            #expect(await session.ended(closed.address), "the surface that was not detached kept its terminal running")
            #expect(!session.server.isWithheld(kept.address), "the detached surface's late reattach ended its terminal")
            #expect(try await session.isLive(kept.address), "the detached surface's late reattach ended its terminal")
            return [detached, sentinel]
        }
    }
}
