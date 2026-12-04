import ServerTestSupport
import XCTest

@testable import ServerKit

// Runs each test against its own zen-server session: own socket, state and config, never the user's server.
class ServerTestCase: XCTestCase {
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
        await MainActor.run { root?.end() }
    }

    @discardableResult
    func hc(_ arguments: [String]) throws -> Int32 {
        let process = hcProcess(arguments)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    final func hcProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = endpoint.executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
            .merging(["HC_SESSION": endpoint.session ?? ""]) { $1 }
        return process
    }

    func eventually(
        _ what: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out waiting for \(what)", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
