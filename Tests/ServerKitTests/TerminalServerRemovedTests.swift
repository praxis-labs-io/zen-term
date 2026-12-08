import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerRemovedTests {
    @Test func aTerminalTheServerForgotReadsAsRemoved_andOneItNeverRanDoesNot() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        var environment = root.endpoint.environment
        environment["HC_RETAIN_MS"] = "0"
        let endpoint = ServerEndpoint(
            executable: root.endpoint.executable, session: root.endpoint.session, environment: environment)
        let connection = ServerConnection(endpoint: endpoint)
        defer { connection.close() }
        let server = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: environment)
        defer { server.close() }
        try await connection.connect()
        let ended = try await connection.run(TerminalRunRequest(argv: ["/usr/bin/true"], cwd: root.scratch.path))

        var removed: Set<String> = []
        var relaunchError: Error?
        await waitUntil("the server to forget the ended terminal", timeout: .seconds(15)) {
            do {
                _ = try await server.relaunchTerminals()
                relaunchError = nil
            } catch {
                relaunchError = error
            }
            removed = await server.removedTerminals(among: [ended.address, "t9z"])
            return !removed.isEmpty
        }

        #expect(relaunchError == nil, "\(String(describing: relaunchError))")
        #expect(removed == [ended.address])
        #expect(try await server.relaunchTerminals().core == connection.coreID)
        #expect(connection.coreID != nil)
    }
}
