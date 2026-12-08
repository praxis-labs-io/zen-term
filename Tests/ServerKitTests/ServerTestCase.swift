import ServerTestSupport
import XCTest
import ZenTermTestSupport

@testable import ServerKit

// Runs each test against its own zen-server session: own socket, state and config, never the user's server.
class ServerTestCase: XCTestCase {
    // A hang guard for a wait on the test's own server, which a loaded CI machine answers slowly.
    static let serverTimeout: Duration = .seconds(20)

    var endpoint: ServerEndpoint!
    var connection: ServerConnection!
    var root: TestServerRoot!

    override func setUp() async throws {
        try await super.setUp()
        guard FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path) else {
            throw XCTSkip("build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        }
        root = try TestServerRoot()
        endpoint = root.endpoint
        connection = ServerConnection(endpoint: endpoint)
        try await connection.connect()
    }

    override func tearDown() async throws {
        await endServer()
        try await super.tearDown()
    }

    final func endServer() async {
        connection?.close()
        let root = root
        await MainActor.run { _ = root?.end() }
    }

    final func setShell(_ shell: String) throws {
        let folder = root.url.appendingPathComponent("c/zenterm-server")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("shell = \(shell)\n".utf8).write(to: folder.appendingPathComponent("config.toml"))
    }

    final func loseProgram(of address: String) async throws {
        kill(try await root.holderPID(), SIGKILL)
        await waitUntil("\(address) to lose its program", timeout: Self.serverTimeout) {
            (try? self.terminalsFile().contains("holder_lost")) == true
        }
    }

    final func terminalsFile() throws -> String {
        let sessions = root.url.appendingPathComponent("s/zenterm-server")
        let session = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: sessions.path).first)
        return try String(
            contentsOf: sessions.appendingPathComponent(session).appendingPathComponent("terminals.json"),
            encoding: .utf8)
    }
}
