import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .enabled(if: TerminalKitResources.ghosttyResourcesPath != nil, "ghostty resources are not staged"))
struct TerminalServerRestartShellRequestTests {
    private let inherited = ["HOME": "/Users/nobody", "PATH": "/usr/bin:/bin"]
    private let bash = ["/opt/homebrew/bin/bash", "-l", "-i"]

    @Test func aShellPaneRestartsInItsOwnIntegratedLaunch() throws {
        let config = TerminalSurfaceConfig(command: bash[0], args: Array(bash.dropFirst()), restartShell: bash)
        let request = try #require(TerminalServer.request(for: config, labels: [:], inherited: inherited))

        #expect(request.restartShell == request.argv)
        #expect(request.restartShell?.contains("--posix") == true)
        #expect(request.params["restart_shell"] as? [String] == request.argv)
    }

    @Test func aProgramPaneRestartsInItsPlainShell() throws {
        let config = TerminalSurfaceConfig(
            command: "/bin/zsh", args: ["-l", "-i", "-c", "nvim"], restartShell: bash)
        let request = try #require(TerminalServer.request(for: config, labels: [:], inherited: inherited))

        #expect(request.restartShell == bash)
    }

    @Test func aTerminalThatIsNotKeptSendsNoRestartShell() throws {
        let config = TerminalSurfaceConfig(
            command: bash[0], args: Array(bash.dropFirst()), restartsWhenLost: false, restartShell: bash)
        let request = try #require(TerminalServer.request(for: config, labels: [:], inherited: inherited))

        #expect(request.restartShell == nil)
    }

    @Test func aConfigWithNoRestartShellLeavesItToTheServer() throws {
        let config = TerminalSurfaceConfig(command: "/bin/sleep", args: ["9"])
        let request = try #require(TerminalServer.request(for: config, labels: [:], inherited: inherited))

        #expect(request.restartShell == nil)
        #expect(request.params["restart_shell"] == nil)
    }
}
