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
