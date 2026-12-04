import XCTest

@testable import ServerKit

// Runs each test against its own zen-server session: own socket, state and config, never the user's server.
class ServerTestCase: XCTestCase {
    static let executable =
        ProcessInfo.processInfo.environment["ZENTERM_SERVER_PATH"]
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
            "../../Server/zenterm-server"
        )
        .standardizedFileURL.path

    var endpoint: ServerEndpoint!
    var connection: ServerConnection!
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        let executable = Self.executable
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw XCTSkip("build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        }
        let tag = UUID().uuidString.prefix(8).lowercased()
        root = URL(fileURLWithPath: "/tmp/zs-\(tag)")
        let state = root.appendingPathComponent("s")
        let config = root.appendingPathComponent("c")
        for folder in [state, config] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        endpoint = ServerEndpoint(
            executable: URL(fileURLWithPath: executable), session: "t\(tag)",
            environment: ["XDG_STATE_HOME": state.path, "XDG_CONFIG_HOME": config.path])
        connection = ServerConnection(endpoint: endpoint)
        try await connection.connect()
    }

    override func tearDown() async throws {
        connection?.close()
        if endpoint != nil { _ = try? hc(["server", "stop"]) }
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    @discardableResult
    func hc(_ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = endpoint.executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
            .merging(["HC_SESSION": endpoint.session ?? ""]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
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
