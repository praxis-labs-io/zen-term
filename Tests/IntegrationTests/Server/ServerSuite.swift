import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// A suite connected to its test's `.testServer` root: its own socket, state and config, never the user's server.
@MainActor
class ServerSuite {
    static let serverTimeout = TestServerRoot.answerTimeout
    nonisolated static let serverIsBuilt = FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)
    nonisolated static let serverBuilt = ConditionTrait.enabled(
        if: serverIsBuilt, "build ZenTerm Server with bin/build-zenterm-server to run the server tests")

    class var serverEnvironment: [String: String] { [:] }

    let root: TestServerRoot
    let connection: ServerConnection

    init() async throws {
        root = try #require(TestServerRoot.current, "the suite needs the .testServer trait")
        connection = root.connection(adding: Self.serverEnvironment)
        try await connection.connect()
    }

    func endServer() {
        connection.close()
        root.end()
    }

    func loseProgram(of address: String) async throws {
        kill(try await root.holderPID(), SIGKILL)
        await waitUntil("\(address) to lose its program", timeout: Self.serverTimeout) {
            (try? self.root.terminalsFile().contains("holder_lost")) == true
        }
    }
}
