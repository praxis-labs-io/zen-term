import Foundation
import ServerKit
import ServerTestSupport
import Testing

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

        let deadline = ContinuousClock.now + .seconds(15)
        var removed: Set<String> = []
        while removed.isEmpty, ContinuousClock.now < deadline {
            _ = try await server.relaunchTerminals()
            removed = await server.removedTerminals(among: [ended.address, "t9z"])
            if removed.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        }

        #expect(removed == [ended.address])
        #expect(try await server.relaunchTerminals().core == connection.coreID)
        #expect(connection.coreID != nil)
    }
}
