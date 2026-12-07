import Foundation
import ServerKit
import ServerTestSupport
import Testing

@testable import TerminalKit

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerEndAddressesTests {
    @Test func endingAfterDetachAllEndsKeptTerminalsForGood() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        let connection = ServerConnection(endpoint: root.endpoint)
        defer { connection.close() }
        try await connection.connect()
        let kept = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path, keep: true))
        let plain = try await connection.run(TerminalRunRequest(argv: ["/bin/sleep", "300"], cwd: root.scratch.path))
        let server = root.terminalServer()
        server.detachAll()

        await server.end([kept.address, plain.address], within: 10)

        let listed = try await server.relaunchTerminals()
        #expect(listed.live.isEmpty, "still running: \(listed.live.map(\.address))")
        #expect(listed.endedForGood.isSuperset(of: [kept.address, plain.address]))
    }

    @Test func endingReturnsAtTheTimeoutWhenTheServerNeverAnswers() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        var environment = root.endpoint.environment
        environment["PATH"] = "/nonexistent"
        let server = TerminalServer(
            executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: root.endpoint.session,
            environment: environment)
        defer { server.close() }
        let started = ContinuousClock.now

        await server.end(["t1"], within: 0.5)

        #expect(ContinuousClock.now - started < .seconds(5))
    }
}
