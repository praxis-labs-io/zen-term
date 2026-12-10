import Darwin
import Foundation
import ServerTestSupport
import Testing

@testable import ServerKit

// A launch restarts a core that is not the bundled server, once, and its programs keep running.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerSkewRestartTests: ServerSuite {
    private var endpoint: ServerEndpoint { root.endpoint }

    private func copyOfTheServer() throws -> ServerEndpoint {
        let copy = root.scratch.appendingPathComponent("copy-\(UUID().uuidString)/zenterm-server")
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: copy)
        return ServerEndpoint(executable: copy, session: endpoint.session, environment: endpoint.environment)
    }

    private func launch(from endpoint: ServerEndpoint, restartsServer: Bool = true) async throws -> ServerStatus {
        let launched = ServerConnection(endpoint: endpoint, restartsServer: restartsServer)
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

        let oneShot = try await launch(from: copy, restartsServer: false)
        #expect(oneShot.pid == first.pid, "a connection that never restarts the server restarted it")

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
