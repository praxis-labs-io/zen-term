import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(
    .leakChecked,
    .serialized,
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"),
    .testServer)
@MainActor
final class LaunchingPaneTests {
    private let root: TestServerRoot

    init() throws {
        root = try #require(TestServerRoot.current)
    }

    private func pane(_ terminal: String) throws -> LaunchingPane {
        var environment = root.endpoint.environment
        environment[LaunchingPane.terminalKey] = terminal
        environment[LaunchingPane.sessionKey] = root.endpoint.session ?? ""
        return try #require(LaunchingPane(environment: environment, serverExecutable: root.endpoint.executable))
    }

    @Test func aFinderLaunch_hasNoLaunchingPane() {
        let executable = URL(fileURLWithPath: "/nonexistent/zenterm-server")
        #expect(LaunchingPane(environment: [:], serverExecutable: executable) == nil)
        #expect(LaunchingPane(environment: [LaunchingPane.terminalKey: ""], serverExecutable: executable) == nil)
    }

    @Test func aPaneInTheDefaultSession_reachesTheDefaultSession() throws {
        let executable = URL(fileURLWithPath: "/nonexistent/zenterm-server")
        let pane = try #require(
            LaunchingPane(
                environment: [LaunchingPane.terminalKey: "t7", LaunchingPane.sessionKey: ""],
                serverExecutable: executable))

        #expect(pane.terminal == "t7")
        #expect(pane.session == nil)
    }

    @Test func tellingThePaneTheUserQuit_recordsTheQuitOnItsProgramsExit() async throws {
        let connection = root.connection()
        try await connection.connect()
        let program = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", "-c", "read line; exit 0"], cwd: "/tmp", labels: ["owner": "zen-1247-tests"],
                columns: 80, rows: 24))

        try await pane(program.address).tellUserQuit(within: 15)
        let attachment = try await connection.attach(program.address, columns: 80, rows: 24) { _ in }
        attachment.write(Data("\n".utf8))

        await waitUntil("the program to exit", timeout: TestServerRoot.answerTimeout) {
            try await !connection.terminal(program.address).isLive
        }
        #expect(try await connection.terminal(program.address).endedByUser == .quit)
    }

    @Test func aPaneTheServerDoesNotKnow_endsTheCallWithoutThrowing() async throws {
        let connection = root.connection()
        try await connection.connect()

        try await pane("t999999").tellUserQuit(within: 15)
    }
}
