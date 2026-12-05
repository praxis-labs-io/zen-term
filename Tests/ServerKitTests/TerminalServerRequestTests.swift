import XCTest

@testable import ServerKit
@testable import TerminalKit

@MainActor
final class TerminalServerRequestTests: XCTestCase {
    private let inherited = ["HOME": "/Users/nobody", "PATH": "/usr/bin:/bin", "ZDOTDIR": "/Users/nobody/zsh"]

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

    func test_theConfiguredTermReplacesXtermGhosttyAndDropsTheBundledTerminfo() throws {
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        let config = TerminalSurfaceConfig(command: "/bin/zsh", args: ["-l"], term: "xterm-256color")
        let request = try XCTUnwrap(TerminalServer.request(for: config, labels: [:], inherited: inherited))

        XCTAssertEqual(request.environment["TERM"], "xterm-256color")
        XCTAssertEqual(request.environment["TERMINFO"], "/usr/share/terminfo")
        XCTAssertEqual(request.environment["TERMINFO_DIRS"], "/usr/share/terminfo")
    }

    func test_aWorkspaceTermOverridesTheConfiguredTerm() throws {
        try XCTSkipIf(TerminalKitResources.ghosttyResourcesPath == nil, "ghostty resources are not staged")
        let screen = TerminalSurfaceConfig(
            command: "/bin/zsh", args: ["-l"], environment: ["TERM": "screen"], term: "xterm-256color")
        let screenRequest = try XCTUnwrap(TerminalServer.request(for: screen, labels: [:], inherited: inherited))
        XCTAssertEqual(screenRequest.environment["TERM"], "screen")
        XCTAssertEqual(screenRequest.environment["TERMINFO"], "/usr/share/terminfo")
        XCTAssertEqual(screenRequest.environment["TERMINFO_DIRS"], "/usr/share/terminfo")

        let kept = TerminalSurfaceConfig(
            command: "/bin/zsh", args: ["-l"],
            environment: ["TERM": "xterm-ghostty", "TERMINFO": "/custom"], term: "xterm-256color")
        let keptRequest = try XCTUnwrap(TerminalServer.request(for: kept, labels: [:], inherited: inherited))
        XCTAssertEqual(keptRequest.environment["TERM"], "xterm-ghostty")
        XCTAssertEqual(keptRequest.environment["TERMINFO"], "/custom")
        XCTAssertNil(keptRequest.environment["TERMINFO_DIRS"])
    }
}
