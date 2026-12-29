import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct TerminalServerMissingFolderTests {
    private nonisolated static let missing = ServerError.refused(
        kind: "spawn_failed", message: #"cannot start "/bin/zsh": No such file or directory (os error 2)"#)

    private final class FakeServer {
        var folders = ["/home"]
        var refusal = missing
        private(set) var requests: [TerminalRunRequest] = []

        func run(_ request: TerminalRunRequest) throws -> ServerTerminal {
            requests.append(request)
            guard let cwd = request.cwd, folders.contains(cwd) else { throw refusal }
            let json = #"{"address":"t1","state":"live","argv":[],"cwd":"\#(cwd)","labels":{},"cols":80,"rows":24}"#
            return try JSONDecoder().decode(ServerTerminal.self, from: Data(json.utf8))
        }
    }

    private func run(_ server: FakeServer, cwd: String? = "/gone", home: String? = "/home", isShell: Bool = true)
        async throws
        -> ServerTerminal
    {
        var request = TerminalRunRequest(argv: ["/bin/zsh", "-l"], cwd: cwd, labels: ["zen.pane": "7"], keep: true)
        request.on = "air"
        return try await TerminalServer.run(
            request, orAt: home, whenShell: isShell, pane: "pane 7", via: { try server.run($0) })
    }

    @Test func aShellWhoseFolderIsGone_runsAgainAtHome_withTheRestOfItsRequest() async throws {
        let server = FakeServer()

        let terminal = try await run(server)

        #expect(terminal.cwd == "/home")
        #expect(server.requests.map(\.cwd) == ["/gone", "/home"])
        var second = try #require(server.requests.last)
        second.cwd = "/gone"
        #expect(second == server.requests.first)
    }

    @Test func aShellWhoseFolderExists_runsOnceInIt() async throws {
        let server = FakeServer()
        server.folders = ["/home", "/repo"]

        #expect(try await run(server, cwd: "/repo").cwd == "/repo")
        #expect(server.requests.count == 1)
    }

    @Test func anythingButAShell_failsInItsOwnFolder() async {
        let server = FakeServer()

        await #expect(throws: Self.missing) { try await run(server, isShell: false) }
        #expect(server.requests.map(\.cwd) == ["/gone"])
    }

    @Test func aMachineThatDoesNotReportItsHome_getsNoSecondRun() async {
        let server = FakeServer()

        await #expect(throws: Self.missing) { try await run(server, home: nil) }
        #expect(server.requests.count == 1)
    }

    @Test func aMissingShell_failsAfterOneTryAtHome_andNoneWhenItWasAtHome() async {
        let server = FakeServer()
        server.folders = []

        await #expect(throws: Self.missing) { try await run(server) }
        #expect(server.requests.map(\.cwd) == ["/gone", "/home"])
        await #expect(throws: Self.missing) { try await run(server, cwd: "/home") }
        #expect(server.requests.count == 3)
        await #expect(throws: Self.missing) { try await run(server, cwd: nil) }
        #expect(server.requests.count == 4)
    }

    @Test(arguments: [
        ServerError.refused(kind: "spawn_failed", message: "the holder did not answer"),
        .refused(kind: "spawn_failed", message: #"cannot start "/bin/zsh": Permission denied (os error 13)"#),
        .refused(kind: "unavailable", message: "the core is stopping"),
        .timedOut(method: "terminal.run", seconds: 15),
        .disconnected,
    ])
    func anotherFailure_neverRunsTheShellTwice(_ refusal: ServerError) async {
        let server = FakeServer()
        server.refusal = refusal

        await #expect(throws: refusal) { try await run(server) }
        #expect(server.requests.count == 1)
    }

    @Test func onlyAConfigThatRunsItsRestartShellIsAShell() {
        let shell = ["/bin/zsh", "-l", "-i"]
        func isShell(_ argv: [String], restartShell: [String]?) -> Bool {
            TerminalServer.isShell(
                TerminalSurfaceConfig(command: argv.first, args: Array(argv.dropFirst()), restartShell: restartShell))
        }

        #expect(isShell(shell, restartShell: shell))
        #expect(!isShell(shell + ["-c", "claude"], restartShell: shell))
        #expect(!isShell(shell, restartShell: nil))
        #expect(!isShell([], restartShell: []))
    }
}
