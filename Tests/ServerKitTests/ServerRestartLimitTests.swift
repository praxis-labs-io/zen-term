import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit

// An `hc` stand-in that records each restart, so a test counts them without a server.
@Suite(.leakChecked)
final class ServerRestartLimitTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-fake-\(UUID().uuidString)")
    private var restarts: URL { folder.appendingPathComponent("restarts") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Issue.record(error, "the stand-in server's folder outlived its test")
        }
    }

    private func fakeServer(connect: String) throws -> ServerEndpoint {
        let status = #"{"version":"1.0.0","pid":1,"uptime_ms":5,"live":0,"holders":[]}"#
        let script = """
            #!/bin/sh
            case "$*" in
            --version) echo "hc 1.0.0" ;;
            "server status --json") echo '\(status)' ;;
            "server restart --json") echo restarted >> "\(restarts.path)"; echo '\(status)' ;;
            connect*) read hello; \(connect) ;;
            esac
            """
        let executable = folder.appendingPathComponent("hc")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return ServerEndpoint(executable: executable)
    }

    private var restartCount: Int {
        ((try? String(contentsOf: restarts, encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    private static let refusal =
        #"echo '{"jsonrpc":"2.0","id":0,"error":{"code":-32000,"message":"protocol generation 1 not supported","data":{"kind":"unsupported_generation","hint":"this core speaks generation 2"}}}'"#
    private static let helloThenDropOnRequest =
        #"echo '{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":true}}'; exec dd bs=1 count=1 of=/dev/null 2>/dev/null"#
    private static let hello = #"echo '{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":true}}'; exec cat"#

    private static func running(_ endpoint: ServerEndpoint) -> RunningExecutable {
        RunningExecutable(path: endpoint.executable.path, file: FileIdentity(path: endpoint.executable.path))
    }

    @Test func aCoreRunningAFileSinceReplacedAtTheBundledPath_isRestarted() async throws {
        let endpoint = try fakeServer(connect: "exit 1")
        let replaced = RunningExecutable(path: endpoint.executable.path, file: FileIdentity(device: 1, inode: 1))
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in replaced })
        defer { connection.close() }

        try? await connection.connect()

        #expect(restartCount == 1)
    }

    @Test func aCoreWhoseExecutableCannotBeRead_isRestartedOncePerLaunch() async throws {
        let endpoint = try fakeServer(connect: "exit 1")
        let unreadable = RunningExecutable(path: nil, file: nil)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in unreadable })
        defer { connection.close() }

        for _ in 0..<3 { try? await connection.connect() }

        #expect(restartCount == 1)
    }

    @Test func aCoreRunningTheBundledExecutable_isNotRestarted() async throws {
        let endpoint = try fakeServer(connect: "exit 1")
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in bundled })
        defer { connection.close() }

        try? await connection.connect()

        #expect(restartCount == 0)
    }

    @Test func aCoreOfAnotherGeneration_isRestarted_andTheConnectThenSucceeds() async throws {
        let endpoint = try fakeServer(
            connect: "if [ -f \"\(restarts.path)\" ]; then \(Self.hello); else \(Self.refusal); fi")
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in bundled })
        defer { connection.close() }

        try await connection.connect()

        #expect(restartCount == 1)
    }

    @Test func twoConnectsRefusedForTheirGenerationAtOnce_bothSucceedAfterOneRestart() async throws {
        let endpoint = try fakeServer(
            connect: "if [ -f \"\(restarts.path)\" ]; then \(Self.hello); else \(Self.refusal); fi")
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in bundled })
        defer { connection.close() }

        async let first: Void = connection.connect()
        async let second: Void = connection.connect()
        _ = try await (first, second)

        #expect(restartCount == 1)
    }

    @Test func aCoreThatMovesToAnotherGenerationAfterTheFirstLink_isLeftRunning() async throws {
        let linked = folder.appendingPathComponent("linked").path
        let firstLink = "touch \"\(linked)\"; \(Self.helloThenDropOnRequest)"
        let endpoint = try fakeServer(connect: "if [ -f \"\(linked)\" ]; then \(Self.refusal); else \(firstLink); fi")
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in bundled })
        defer { connection.close() }
        try await connection.connect()

        await #expect(throws: ServerError.disconnected) { try await connection.terminals() }

        var refusal: ServerError?
        await waitUntil("a reconnect to meet the moved core", timeout: .seconds(10)) {
            do {
                try await connection.connect()
            } catch {
                refusal = error as? ServerError
            }
            return refusal != nil
        }

        #expect(refusal == .unsupportedGeneration(app: 1, server: 2))
        #expect(restartCount == 0, "a running app restarted the server another launch had moved")
    }

    @Test func aCoreStillOfAnotherGenerationAfterItsRestart_failsWithoutRestartingAgain() async throws {
        let endpoint = try fakeServer(connect: Self.refusal)
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(endpoint: endpoint, generation: 1, executableOf: { _ in bundled })
        defer { connection.close() }

        for _ in 0..<2 {
            do {
                try await connection.connect()
                Issue.record("connected across protocol generations")
            } catch {
                #expect(error as? ServerError == .unsupportedGeneration(app: 1, server: 2))
            }
        }

        #expect(restartCount == 1)
    }
}
