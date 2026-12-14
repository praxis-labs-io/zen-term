import ServerKit
import XCTest

final class ShellIntegrationRearmTests: XCTestCase {
    private func keptTail(in shellArgv: [String]) -> String {
        let script = PaneLaunchScript.argv(running: "make", in: shellArgv, closesOnExit: false, marksExit: false)
        return script.last?.components(separatedBy: "make; ").last ?? ""
    }

    func test_zshRestagesItsIntegrationBeforeItsExec_andAppleBashFishAndShExecPlain() {
        XCTAssertEqual(
            keptTail(in: ["/bin/zsh", "-l", "-i"]),
            "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
                + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
                + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; exec /bin/zsh -l -i")
        for shell in ["/bin/bash", "/opt/homebrew/bin/fish", "/bin/sh"] {
            XCTAssertEqual(keptTail(in: [shell, "-l", "-i"]), "exec \(shell) -l -i", shell)
        }
    }

    func test_nuAndElvishRestageTheirIntegrationsDataDirectory_andNuLoadsItsModule() {
        let restage =
            "if [ -n \"${GHOSTTY_RESOURCES_DIR-}\" ] && [ -d \"$GHOSTTY_RESOURCES_DIR/shell-integration\" ]; then "
            + "export GHOSTTY_SHELL_INTEGRATION_XDG_DIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration\"; "
            + "export XDG_DATA_DIRS=\"$GHOSTTY_SHELL_INTEGRATION_XDG_DIR${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}\"; "
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/nu", "-l", "-i"]),
            restage + "exec /opt/bin/nu --execute 'use ghostty *' -l -i; fi; exec /opt/bin/nu -l -i")
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/elvish"]), restage + "exec /opt/bin/elvish; fi; exec /opt/bin/elvish")
        XCTAssertEqual(
            keptTail(in: ["/opt/bin/nu", "--command", "x"]),
            restage + "exec /opt/bin/nu --command x; fi; exec /opt/bin/nu --command x")
    }

    func test_aConfiguredPosixShellOutsideTheKnownFamilies_stillReadsItsOwnScript() {
        let argv = PaneLaunchScript.argv(
            running: "make", in: ["/usr/bin/mksh", "-l", "-i"], closesOnExit: false, marksExit: true)

        XCTAssertEqual(Array(argv.prefix(4)), ["/usr/bin/mksh", "-l", "-i", "-c"])
    }
}
