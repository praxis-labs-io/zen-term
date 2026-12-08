import XCTest

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class TerminalServerRequestTests: XCTestCase {
    private let inherited = ["HOME": "/Users/nobody", "PATH": "/usr/bin:/bin", "ZDOTDIR": "/Users/nobody/zsh"]

    func test_liveTerminalsLeaveOutFinishedOnes_andOnesOnAnotherMachine() throws {
        func record(_ address: String, _ state: String) -> String {
            #"{"address":"\#(address)","state":"\#(state)","argv":[],"cwd":"/w","labels":{},"cols":80,"rows":24}"#
        }
        let json = "[\(record("t1", "live")),\(record("t2", "finished")),\(record("rohan/t7", "live"))]"
        let listed = try JSONDecoder().decode([ServerTerminal].self, from: Data(json.utf8))

        XCTAssertEqual(TerminalServer.liveHere(listed), [LiveTerminal(address: "t1", cwd: "/w", labels: [:])])
    }

    func test_anAddedMachinesTerminalIsNotAnAgentHere() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let blocked = ServerProgramStatus(report: .init(state: "blocked"), turn: 0)

        server.statusChanged("laptop/t3", blocked)
        server.statusChanged("t3", blocked)

        XCTAssertEqual(Array(server.programStatuses.keys), ["t3"])
    }

    func test_theRequestCarriesTheAppsEnvironmentUnderTheIntegrationAndThePanesOwnVariables() throws {
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        let config = TerminalSurfaceConfig(
            command: "/bin/zsh", args: ["-l", "-i"], workingDirectory: URL(fileURLWithPath: "/tmp/work"),
            environment: ["ZEN_PANE": "7", "PATH": "/opt/bin"])
        let request = try XCTUnwrap(
            TerminalServer.request(for: config, labels: ["zen.tab": "3"], inherited: inherited))
        let launch = ShellIntegrationLaunch(argv: ["/bin/zsh", "-l", "-i"], inherited: inherited)

        XCTAssertEqual(request.argv, launch.argv)
        XCTAssertEqual(request.cwd, "/tmp/work")
        XCTAssertEqual(request.labels, ["zen.tab": "3"])
        XCTAssertEqual(request.environment["HOME"], "/Users/nobody")
        XCTAssertEqual(request.environment["PATH"], "/opt/bin")
        XCTAssertEqual(request.environment["ZEN_PANE"], "7")
        XCTAssertEqual(request.environment["ZDOTDIR"], launch.environment["ZDOTDIR"])
        XCTAssertEqual(request.environment["GHOSTTY_ZSH_ZDOTDIR"], "/Users/nobody/zsh")
        XCTAssertEqual(request.environment["TERM"], "xterm-ghostty")
    }

    func test_aConfigWithNoCommandMakesNoRequest() {
        XCTAssertNil(TerminalServer.request(for: TerminalSurfaceConfig(), labels: [:], inherited: inherited))
    }
}
