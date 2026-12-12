import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class TerminalServerPutTests: ServerSuite {
    private lazy var server = root.terminalServer()

    @Test func aPutFileLandsBesideItsTerminal_withItsName() async throws {
        let terminal = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sh", "-c", "sleep 60"], cwd: "/tmp", columns: 80, rows: 24))
        let bytes = Data("zen-put".utf8)

        let path = try await server.put(bytes, named: "CleanShot 2026-12-10.png", beside: terminal.address)

        #expect(URL(fileURLWithPath: path).lastPathComponent == "CleanShot_2026-12-10.png", "names land in ASCII")
        #expect(FileManager.default.contents(atPath: path) == bytes)
        _ = try await connection.kill(terminal.address, caller: nil, byUser: false)
    }
}
