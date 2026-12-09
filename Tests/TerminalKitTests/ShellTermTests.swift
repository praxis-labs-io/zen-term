import XCTest

// The ssh wrapper's text, and that the GhosttyKit build copies it into ghostty's integration.
final class ShellTermTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func test_sshWrapperCallsCommandSsh() throws {
        let dir = Self.repoRoot.appendingPathComponent("Sources/TerminalKit/shell-integration/zenterm")
        for name in ["ssh.bash", "ssh.zsh", "ssh.fish"] {
            let text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(text.contains("xterm-ghostty"), name)
            XCTAssertTrue(text.contains("xterm-256color"), name)
            XCTAssertTrue(text.contains("command ssh"), name)
            XCTAssertFalse(text.contains("GHOSTTY_BIN_DIR"), name)
            XCTAssertFalse(text.contains("+ssh"), name)
        }
    }

    func test_ghosttyKitBuildInstallsTheWrapper() throws {
        let build = try String(
            contentsOf: Self.repoRoot.appendingPathComponent("bin/build-ghosttykit"), encoding: .utf8)
        let installer = try String(
            contentsOf: Self.repoRoot.appendingPathComponent("bin/lib/zenterm-shell-integration.py"),
            encoding: .utf8)
        XCTAssertTrue(build.contains("zenterm-shell-integration.py"))
        for name in ["ssh.bash", "ssh.zsh", "ssh.fish"] {
            XCTAssertTrue(installer.contains(name), name)
            XCTAssertTrue(installer.contains("shell-integration/zenterm/\(name)"), name)
        }
        XCTAssertFalse(installer.contains("ssh-env"))
        XCTAssertFalse(installer.contains("ssh-terminfo"))
    }
}
