import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerEndEveryTerminalTests {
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

        await server.endEveryTerminal(by: .user, within: 10)

        let listed = try await server.relaunchTerminals()
        #expect(listed.live.isEmpty, "still running: \(listed.live.map(\.address))")
        #expect(listed.endedForGood.isSuperset(of: [kept.address, plain.address]))
    }

    @Test func endingReturnsAtTheTimeoutWhenTheServerNeverAnswers() async throws {
        let silent = FileManager.default.temporaryDirectory.appendingPathComponent("zs-silent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: silent) }
        try Data("#!/bin/sh\nexec sleep 10\n".utf8).write(to: silent)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: silent.path)
        let server = TerminalServer(executable: silent, session: nil)
        defer { server.close() }
        let started = ContinuousClock.now

        await server.endEveryTerminal(by: .user, within: 0)

        #expect(ContinuousClock.now - started < .seconds(5), "the end waited out the server's hello deadline")
    }
}
