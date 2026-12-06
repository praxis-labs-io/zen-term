import TerminalKit
import XCTest

final class ShellIntegrationRearmTests: XCTestCase {
    func test_onlyZshNeedsTheIntegrationRestagedBeforeAnExec() {
        XCTAssertEqual(
            ShellIntegrationLaunch.rearmScript(for: "/bin/zsh"),
            "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
                + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
                + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; ")
        for shell in ["/bin/bash", "/opt/homebrew/bin/bash", "/opt/homebrew/bin/fish", "/bin/sh"] {
            XCTAssertEqual(ShellIntegrationLaunch.rearmScript(for: shell), "", shell)
        }
    }
}
