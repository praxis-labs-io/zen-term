import Darwin
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// A launch restarts a core that is not the bundled server, once, and its programs keep running.
@MainActor
@Suite(.serialized, ServerSuite.serverBuilt, .testServer)
final class ServerSkewRestartTests: ServerSuite {
    private var endpoint: ServerEndpoint { root.endpoint }

    private func copyOfTheServer() throws -> ServerEndpoint {
        let copy = root.scratch.appendingPathComponent("copy-\(UUID().uuidString.prefix(4))/zenterm-server")
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: copy)
        return ServerEndpoint(executable: copy, session: endpoint.session, environment: endpoint.environment)
    }

    private func launch(from endpoint: ServerEndpoint) async throws -> ServerStatus {
        let launched = ServerConnection(endpoint: endpoint)
        defer { launched.close() }
        try await launched.connect()
        return try endpoint.status()
    }

    private func coreRuns(_ status: ServerStatus, from endpoint: ServerEndpoint) throws -> Bool {
        try endpoint.skew(of: status) == nil
    }

    @Test func aLaunchFromTheSameExecutableLeavesTheCoreRunning() async throws {
        let before = try endpoint.status()

        let after = try await launch(from: endpoint)

        #expect(after.pid == before.pid, "a core running the bundled server was restarted")
    }

    @Test func twoCopiesSharingASessionRestartTheCoreOnEachLaunch_andAProgramOutlivesEveryRestart() async throws {
        let request = TerminalRunRequest(argv: ["/bin/sh", "-c", "exec sleep 300"], cwd: nil, environment: [:])
        let terminal = try await connection.run(request)
        let program = try #require(terminal.pid)
        let first = try endpoint.status()
        connection.close()
        let copy = try copyOfTheServer()

        let second = try await launch(from: copy)
        #expect(second.pid != first.pid, "a core running another executable was left running")
        #expect(try coreRuns(second, from: copy), "the restart did not start the launching copy's server")
        #expect(second.holders.filter { !$0.current }.map(\.terminals) == [1], "no holder drains the program")
        let report = endpoint.statusReport()
        #expect(report.contains("(not the bundled server at \(endpoint.executable.path))"), Comment(rawValue: report))
        #expect(report.contains(": draining, 1 live terminals"), Comment(rawValue: report))

        let third = try await launch(from: endpoint)
        #expect(third.pid != second.pid, "the first copy's launch left the second copy's core running")
        #expect(try coreRuns(third, from: endpoint))

        #expect(kill(pid_t(program), 0) == 0, "the program did not outlive the restarts")
        #expect(third.live == 1, "the restarted core lost the terminal")
    }

    @Test func anInstallThatReplacesTheServerAtItsPath_restartsTheCore_andAProgramOutlivesIt() async throws {
        let request = TerminalRunRequest(argv: ["/bin/sh", "-c", "exec sleep 300"], cwd: nil, environment: [:])
        let terminal = try await connection.run(request)
        let program = try #require(terminal.pid)
        connection.close()
        let installed = try copyOfTheServer()
        let before = try await launch(from: installed)
        let started = try #require(RunningExecutable(of: before.pid).file)
        #expect(started == FileIdentity(path: installed.executable.path))
        let staged = try copyOfTheServer().executable
        try FileManager.default.removeItem(at: installed.executable)
        try FileManager.default.moveItem(at: staged, to: installed.executable)
        let stale = RunningExecutable(of: before.pid)
        #expect(
            stale.path.flatMap(FileIdentity.init(path:)) == FileIdentity(path: installed.executable.path),
            "macOS no longer reports the installed path for the core")
        #expect(stale.file == started, "the core's file is not the one it started from")
        #expect(stale.file != FileIdentity(path: installed.executable.path))
        let report = installed.statusReport()
        #expect(
            report.contains("(the file an install replaced there, not the bundled server)"), Comment(rawValue: report))

        let after = try await launch(from: installed)

        #expect(after.pid != before.pid, "a core running the replaced file was left running")
        #expect(try coreRuns(after, from: installed), "the restart did not start the installed server")
        let relaunched = try await launch(from: installed)
        #expect(relaunched.pid == after.pid, "a core running the installed file restarted")
        #expect(kill(pid_t(program), 0) == 0, "the program did not outlive the restart")
        #expect(after.live == 1, "the restarted core lost the terminal")
    }
}

// An `hc` stand-in that records each restart, so a test counts them without a server.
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
    private static let helloThenDrop =
        #"echo '{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":true}}'; sleep 0.3"#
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
        let firstLink = "touch \"\(linked)\"; \(Self.helloThenDrop)"
        let endpoint = try fakeServer(connect: "if [ -f \"\(linked)\" ]; then \(Self.refusal); else \(firstLink); fi")
        let bundled = Self.running(endpoint)
        let connection = ServerConnection(
            endpoint: endpoint, generation: 1, reconnectDelays: [0.05], executableOf: { _ in bundled })
        defer { connection.close() }
        try await connection.connect()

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
