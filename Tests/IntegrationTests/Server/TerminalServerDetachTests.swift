import AppKit
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// A closed surface that was not detached ends its terminal: the sentinel that the detached close had its chance.
@MainActor
@Suite(.leakChecked, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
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

        func awaitEnded(_ address: String, sourceLocation: SourceLocation = #_sourceLocation) async {
            await waitUntil(
                "the surface that was not detached to end its terminal", timeout: .seconds(20),
                sourceLocation: sourceLocation
            ) { (try? await isLive(address)) == false }
        }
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
        for surface in surfaces { surface.terminate(by: .agent) }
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
            await waitUntil("the surfaces to show their terminals", timeout: .seconds(20)) {
                detached.isStarted && sentinel.isStarted
            }
            let link = try #require(session.server.linkForTesting(of: detached))

            session.server.detach([detached])
            detached.terminate(by: .agent)
            sentinel.terminate(by: .agent)
            withExtendedLifetime(link) {}

            await session.awaitEnded(closed.address)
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
            detached.terminate(by: .agent)

            let sentinel = session.reattached(to: closed)
            sentinel.terminate(by: .agent)

            await session.awaitEnded(closed.address)
            #expect(!session.server.isWithheld(kept.address), "the detached surface's late reattach ended its terminal")
            #expect(try await session.isLive(kept.address), "the detached surface's late reattach ended its terminal")
            return [detached, sentinel]
        }
    }
}
