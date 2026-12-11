import ServerKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class ShellLaunchTests: XCTestCase {
    private var originalConfig: GeneralConfig!

    override func setUp() {
        super.setUp()
        originalConfig = GeneralConfig.current
    }

    override func tearDown() {
        GeneralConfig.setCurrentForTesting(originalConfig)
        super.tearDown()
    }

    private var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    private func withConfig(shell: String? = nil, shellArgs: [String] = []) {
        var config = GeneralConfig.builtIn
        config.shell = shell
        config.shellArgs = shellArgs
        GeneralConfig.setCurrentForTesting(config)
    }

    func test_shell_defaultsToLoginShell_whenNoCustomShell() {
        withConfig(shell: nil)
        let config = ShellLaunch.shell(cwd: URL(fileURLWithPath: "/tmp"))
        XCTAssertNil(config.command, "no configured shell → backend rewrites argv[0] to a login shell")
        XCTAssertEqual(config.args, [])
        XCTAssertEqual(config.workingDirectory, URL(fileURLWithPath: "/tmp"))
    }

    func test_shell_usesCustomShellWithLoginInteractiveArgsByDefault() {
        withConfig(shell: "/bin/bash")
        let config = ShellLaunch.shell(cwd: URL(fileURLWithPath: "/tmp"))
        XCTAssertEqual(config.command, "/bin/bash")
        XCTAssertEqual(config.args, ["-l", "-i"], "a configured shell keeps login+interactive semantics")
    }

    func test_shell_honorsCustomShellArgs() {
        withConfig(shell: "/bin/bash", shellArgs: ["-x", "--norc"])
        let config = ShellLaunch.shell(cwd: nil)
        XCTAssertEqual(config.command, "/bin/bash")
        XCTAssertEqual(config.args, ["-x", "--norc"], "user shell-args override the login+interactive default")
    }

    func test_shell_defaultsCwdToHome_whenNil() {
        withConfig(shell: nil)
        XCTAssertEqual(ShellLaunch.shell(cwd: nil).workingDirectory, home)
    }

    func test_aShellOnAnotherMachineRunsItsLoginShellInItsHome_ignoringThisMacsShellKey() {
        withConfig(shell: "/opt/homebrew/bin/fish", shellArgs: ["--private"])
        let machine = ShellMachine.machine(
            "air", MachineFacts(home: "/home/deploy", shell: ["/usr/bin/bash"], integration: nil))

        let shell = ShellLaunch.shell(cwd: nil, on: machine)
        let program = ShellLaunch.program("htop", cwd: nil, on: machine)

        XCTAssertEqual(shell.command, "/usr/bin/bash")
        XCTAssertEqual(shell.args, ["-l", "-i"])
        XCTAssertEqual(shell.restartShell, ["/usr/bin/bash", "-l", "-i"])
        XCTAssertEqual(shell.workingDirectory?.path, "/home/deploy")
        XCTAssertEqual(program.command, "/usr/bin/bash")
        XCTAssertEqual(program.workingDirectory?.path, "/home/deploy")
        XCTAssertEqual(shell.machine, "air")
        XCTAssertEqual(program.machine, "air")
        XCTAssertNil(ShellLaunch.shell(cwd: nil).machine)
    }

    func test_aShellOnAnotherMachineRunsTheShellItsOwnConfigNames_asThisMacReadsItsKey() {
        withConfig(shell: "/opt/homebrew/bin/fish", shellArgs: ["--private"])
        func on(_ configured: [String]) -> ShellMachine {
            .machine(
                "air",
                MachineFacts(
                    home: "/home/deploy", shell: ["/usr/bin/bash"], integration: nil, configuredShell: configured))
        }

        let alone = ShellLaunch.shell(cwd: nil, on: on(["/usr/bin/zsh"]))
        let withArgs = ShellLaunch.shell(cwd: nil, on: on(["/usr/bin/nu", "--no-std-lib"]))
        let program = ShellLaunch.program("htop", cwd: nil, on: on(["/usr/bin/zsh"]))

        XCTAssertEqual(alone.restartShell, ["/usr/bin/zsh", "-l", "-i"])
        XCTAssertEqual(withArgs.restartShell, ["/usr/bin/nu", "--no-std-lib"])
        XCTAssertEqual([withArgs.command].compactMap { $0 } + withArgs.args, ["/usr/bin/nu", "--no-std-lib"])
        XCTAssertEqual(program.command, "/usr/bin/zsh")
    }

    func test_aMachineIsNamedWithTheFactsItsServerListed_andNoNameIsThisMac() {
        let facts = MachineFacts(home: "/home/deploy", shell: ["/usr/bin/bash"], integration: nil)
        let listed = [TerminalKit.Machine(id: "1", name: "air", state: .connected, facts: facts)]

        XCTAssertEqual(ShellMachine.named(nil, among: listed), .thisMac)
        XCTAssertEqual(ShellMachine.named("air", among: listed), .machine("air", facts))
        XCTAssertEqual(ShellMachine.named("box", among: listed).shellArgv, PaneLaunchScript.unreportedLoginShell)
    }

    func test_aMachineWhoseServerReportsNoShell_startsCshAndTcshWithTheLoginFlagAlone() {
        XCTAssertEqual(
            PaneLaunchScript.unreportedLoginShell,
            [
                "/bin/sh", "-c",
                #"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" -l;; *) exec "${SHELL:-/bin/sh}" -l -i;; esac"#,
            ])
    }

    func test_aMachineWhoseServerReportsNoShell_runsTheAccountsOwnLoginShell() {
        let machine = ShellMachine.machine("box", MachineFacts(home: nil, shell: nil, integration: nil))

        let shell = ShellLaunch.shell(cwd: URL(fileURLWithPath: "/home/old"), on: machine)

        XCTAssertEqual([shell.command].compactMap { $0 } + shell.args, PaneLaunchScript.unreportedLoginShell)
        XCTAssertEqual(shell.restartShell, PaneLaunchScript.unreportedLoginShell)
        XCTAssertEqual(shell.workingDirectory?.path, "/home/old")
        XCTAssertNil(ShellLaunch.shell(cwd: nil, on: machine).workingDirectory)
    }

    func test_shell_mergesEnv() {
        withConfig(shell: nil)
        let config = ShellLaunch.shell(cwd: nil, env: ["ZEN_PANE": "7"])
        XCTAssertEqual(config.environment["ZEN_PANE"], "7")
    }

    func test_program_wrapsCommandInLoginShellThatReExecs() {
        withConfig(shell: "/bin/zsh")
        let config = ShellLaunch.program("nvim .", cwd: URL(fileURLWithPath: "/work"))
        XCTAssertEqual(config.command, "/bin/zsh")
        XCTAssertEqual(
            config.args,
            [
                "-l", "-i", "-c",
                "printf '\\033]2;%s\\007' 'nvim .'; nvim .; "
                    + "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
                    + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
                    + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; exec /bin/zsh -l -i",
            ])
        XCTAssertEqual(config.workingDirectory, URL(fileURLWithPath: "/work"))
    }

    private let onceMark =
        "__zen_mark() { [ -n \"${__zen_marked-}\" ] || { __zen_marked=1; printf '\\033]133;D;%d\\007' \"$1\"; }; "
        + "return \"$1\"; }; "

    private func closingRun(_ command: String) -> [String] {
        PaneLaunchScript.argv(running: command, in: ShellMachine.thisMac.shellArgv, closesOnExit: true, marksExit: true)
    }

    private func keptRun(_ command: String) -> [String] {
        PaneLaunchScript.argv(
            running: command, in: ShellMachine.thisMac.shellArgv, closesOnExit: false, marksExit: true)
    }

    func test_aProgramThatClosesItsPaneUnderZsh_marksItsExitInlineAndOnTheShellsExit_andStartsNoShell() {
        withConfig(shell: "/bin/zsh")
        XCTAssertEqual(
            Array(closingRun("npm test").dropFirst()),
            [
                "-l", "-i", "-c",
                "printf '\\033]2;%s\\007' 'npm test'; \(onceMark)"
                    + "__zen_exit_mark() { __zen_mark $?; }; zshexit_functions+=(__zen_exit_mark); "
                    + "printf '\\033]133;C\\007'; npm test\n__zen_mark $?; ",
            ])
    }

    func test_aKeptProgramUnderBash_chainsItsExitMarkOntoTheExistingExitTrap_thenStartsTheShell() {
        withConfig(shell: "/bin/bash")
        XCTAssertEqual(
            keptRun("npm test").last,
            "printf '\\033]2;%s\\007' 'npm test'; \(onceMark)"
                + "eval \"set -- $(trap -p EXIT)\"; __zen_prev=${3-}; set --; "
                + "trap '__zen_mark $?; eval \"$__zen_prev\"' EXIT; "
                + "printf '\\033]133;C\\007'; npm test\n__zen_mark $?; exec /bin/bash -l -i")
    }

    func test_aMarkedProgramsExitHook_followsWhatEachPosixShellCanReadOfAnExistingTrap() {
        let chained = "trap '__zen_mark $?; eval \"$__zen_prev\"' EXIT; "
        let hooks = [
            "/bin/sh": "if [ -n \"${BASH_VERSION-}\" ]; then eval \"set -- $(trap -p EXIT)\"; __zen_prev=${3-}; "
                + "set --; \(chained)fi; ",
            "/bin/ksh": "__zen_prev=$(trap -p EXIT); \(chained)",
            "/bin/dash": "",
        ]
        for (shell, hook) in hooks {
            withConfig(shell: shell)
            XCTAssertEqual(
                closingRun("make").last,
                "printf '\\033]2;%s\\007' 'make'; \(onceMark)\(hook)printf '\\033]133;C\\007'; make\n__zen_mark $?; ",
                shell)
        }
    }

    func test_aProgramThatClosesItsPaneUnderFish_marksItsExitInline() {
        withConfig(shell: "/usr/local/bin/fish")
        XCTAssertEqual(
            closingRun("npm test").last,
            "printf '\\033]2;%s\\007' 'npm test'; printf '\\033]133;C\\007'; npm test; "
                + "printf '\\033]133;D;%d\\007' $status; ")
    }

    func test_aProgramUnderNu_runsItsScriptInSh_thenExecsNu_andRestartsIntoNu() {
        withConfig(shell: "/opt/homebrew/bin/nu")
        let config = ShellLaunch.program("make", cwd: nil)

        XCTAssertEqual(config.command, "/bin/sh")
        XCTAssertEqual(Array(config.args.prefix(3)), ["-l", "-i", "-c"])
        XCTAssertTrue(config.args.last?.hasSuffix("; exec /opt/homebrew/bin/nu -l -i") == true, "\(config.args)")
        XCTAssertEqual(config.restartShell, ["/opt/homebrew/bin/nu", "-l", "-i"])
    }

    func test_aProgramOnAMachineWhoseConfigNamesElvish_runsItsScriptInSh_thenExecsElvish() {
        let facts = MachineFacts(
            home: "/home/d", shell: ["/bin/bash"], integration: nil, configuredShell: ["/usr/bin/elvish", "-norc"])
        let config = ShellLaunch.program("make", cwd: nil, on: .machine("box", facts))

        XCTAssertEqual(config.command, "/bin/sh")
        XCTAssertTrue(config.args.last?.hasSuffix("; exec /usr/bin/elvish -norc") == true, "\(config.args)")
        XCTAssertEqual(config.restartShell, ["/usr/bin/elvish", "-norc"])
    }

    func test_program_doesNotRearmIntegration_forANonZshShell() {
        withConfig(shell: "/usr/local/bin/fish")
        let config = ShellLaunch.program("nvim .", cwd: nil)
        XCTAssertEqual(
            config.args,
            [
                "-l", "-i", "-c", "printf '\\033]2;%s\\007' 'nvim .'; nvim .; exec /usr/local/bin/fish -l -i",
            ])
    }

    func test_program_marksAnAgentsExit_soAnEarlyExitNeedsNoBusyPoll() {
        withConfig(shell: "/bin/zsh")
        let script = ShellLaunch.program("claude --resume", cwd: nil).args.last
        XCTAssertEqual(
            script?.contains("printf '\\033]133;C\\007'; claude --resume\n__zen_mark $?; "), true,
            "the exit mark carries the agent's own status, right where it exits")
    }

    func test_program_marksAnAgentsExit_withFishStatusUnderFish() {
        withConfig(shell: "/usr/local/bin/fish")
        XCTAssertEqual(
            ShellLaunch.program("claude", cwd: nil).args.last,
            "printf '\\033]2;%s\\007' 'claude'; printf '\\033]133;C\\007'; claude; "
                + "printf '\\033]133;D;%d\\007' $status; "
                + "exec /usr/local/bin/fish -l -i",
            "$? is a syntax error in fish")
    }

    func test_program_leavesANonAgentProgramUnmarked() {
        withConfig(shell: "/bin/zsh")
        let script = try? XCTUnwrap(ShellLaunch.program("nvim .", cwd: nil).args.last)
        XCTAssertEqual(script?.contains("133;"), false, "only an agent's exit is reported")
    }

    func test_program_titlesThePaneWithItsCommand_quotingASingleQuote() {
        withConfig(shell: "/bin/zsh")
        let script = ShellLaunch.program(#"echo "it's""#, cwd: nil).args.last ?? ""
        XCTAssertTrue(script.hasPrefix(#"printf '\033]2;%s\007' 'echo "it'\''s"'; echo "it's"; "#), script)
    }

    func test_program_titlesAMultiLineCommandOnOneLine() {
        withConfig(shell: "/bin/zsh")
        let script = ShellLaunch.program("make\nmake test", cwd: nil).args.last ?? ""
        XCTAssertTrue(script.hasPrefix(#"printf '\033]2;%s\007' 'make make test'; "#), script)
    }

    private func title(launching command: String) -> String {
        withConfig(shell: "/bin/zsh")
        let script = ShellLaunch.program(command, cwd: nil).args.last ?? ""
        let prefix = #"printf '\033]2;%s\007' '"#
        guard script.hasPrefix(prefix), let end = script.range(of: "'; ") else { return script }
        return String(script[script.index(script.startIndex, offsetBy: prefix.count)..<end.lowerBound])
    }

    func test_program_titlesACommandUnder256BytesWhole() {
        let command = String(repeating: "x", count: 255)
        XCTAssertEqual(title(launching: command), command)
    }

    func test_program_cutsATitleOf256BytesOrMoreTo255BytesEndingInAnEllipsis() {
        let title = title(launching: String(repeating: "x", count: 256))
        XCTAssertEqual(title, String(repeating: "x", count: 252) + "\u{2026}")
        XCTAssertEqual(title.utf8.count, 255)
    }

    func test_program_cutsALongTitleOnACharacterBoundary() {
        let title = title(launching: "echo " + String(repeating: "\u{e9}", count: 200))
        XCTAssertEqual(title, "echo " + String(repeating: "\u{e9}", count: 123) + "\u{2026}")
        XCTAssertEqual(title.utf8.count, 254)
    }

    func test_program_titlesThePaneWithFishQuoting_underFish() {
        withConfig(shell: "/usr/local/bin/fish")
        let script = ShellLaunch.program(#"echo 'a\b'"#, cwd: nil).args.last ?? ""
        XCTAssertTrue(script.hasPrefix(#"printf '\033]2;%s\007' 'echo \'a\\b\''; "#), script)
    }

    func test_program_injectsEnvAndDefaultsCwdToHome() {
        withConfig(shell: nil)
        let config = ShellLaunch.program("claude", cwd: nil, env: ["FOO": "bar"])
        XCTAssertEqual(config.environment["FOO"], "bar")
        XCTAssertEqual(config.workingDirectory, home)
    }

    func test_restartShell_isTheLoginShellWhenNoneIsConfigured() {
        withConfig(shell: nil)
        let argv = PaneLaunchScript.loginArgv(ShellLaunch.userShell)
        XCTAssertEqual(ShellLaunch.shell(cwd: nil).restartShell, argv)
        XCTAssertEqual(ShellLaunch.resolvingShell(ShellLaunch.shell(cwd: nil)).restartShell, argv)
        XCTAssertEqual(ShellLaunch.program("nvim .", cwd: nil).restartShell, argv)
    }

    func test_restartShell_isTheConfiguredShellWithItsArguments() {
        withConfig(shell: "/usr/local/bin/fish", shellArgs: ["--private"])
        let argv = ["/usr/local/bin/fish", "--private"]
        let shell = ShellLaunch.shell(cwd: nil)
        XCTAssertEqual(shell.restartShell, argv)
        XCTAssertEqual(shell.command, argv[0], "a shell pane runs its own restart shell")
        XCTAssertEqual(shell.args, Array(argv.dropFirst()))
        XCTAssertEqual(ShellLaunch.program("nvim .", cwd: nil).restartShell, argv)
    }

    func test_aProgramPaneFallsBackToTheConfiguredShellWithItsArguments() {
        withConfig(shell: "/usr/local/bin/fish", shellArgs: ["--private", "-C", "set x 'a b'"])
        let script = ShellLaunch.program("nvim .", cwd: nil).args.last ?? ""
        XCTAssertTrue(script.hasSuffix(#"exec /usr/local/bin/fish --private -C 'set x \'a b\''"#), script)
    }

    func test_resolvingShell_runsTheRestartShellTheConfigWasBuiltWith() {
        withConfig(shell: nil)
        let built = ShellLaunch.shell(cwd: nil)
        withConfig(shell: "/usr/local/bin/fish")
        let resolved = ShellLaunch.resolvingShell(built)
        XCTAssertEqual([resolved.command ?? ""] + resolved.args, built.restartShell)
    }

    private let cshLogin = """
        set loginsh
        if ( -r /etc/csh.cshrc ) source /etc/csh.cshrc
        if ( -r /etc/csh.login ) source /etc/csh.login
        if ( $?tcsh && -r ~/.tcshrc ) then
        source ~/.tcshrc
        else if ( -r ~/.cshrc ) then
        source ~/.cshrc
        endif
        if ( -r ~/.login ) source ~/.login

        """

    func test_loginArgv_startsCshAndTcshWithTheLoginFlagAlone_andOtherShellsLoginAndInteractive() {
        XCTAssertEqual(PaneLaunchScript.loginArgv("/bin/csh"), ["/bin/csh", "-l"])
        XCTAssertEqual(PaneLaunchScript.loginArgv("/opt/local/bin/tcsh"), ["/opt/local/bin/tcsh", "-l"])
        XCTAssertEqual(PaneLaunchScript.loginArgv("/bin/zsh"), ["/bin/zsh", "-l", "-i"])
        XCTAssertEqual(
            PaneLaunchScript.loginArgv("/bin/csh", running: "make"), ["/bin/csh", "-f", "-c", cshLogin + "make"])
        XCTAssertEqual(
            PaneLaunchScript.loginArgv("/bin/tcsh", running: "make"), ["/bin/tcsh", "-f", "-c", cshLogin + "make"])
        XCTAssertEqual(PaneLaunchScript.loginArgv("/bin/zsh", running: "make"), ["/bin/zsh", "-l", "-i", "-c", "make"])
    }

    func test_aConfiguredTcshWithNoShellArgs_startsWithTheLoginFlagAlone_andShellArgsStillWin() {
        withConfig(shell: "/bin/tcsh")
        let shell = ShellLaunch.shell(cwd: nil)
        XCTAssertEqual(shell.command, "/bin/tcsh")
        XCTAssertEqual(shell.args, ["-l"])
        XCTAssertEqual(shell.restartShell, ["/bin/tcsh", "-l"])

        withConfig(shell: "/bin/tcsh", shellArgs: ["-f"])
        XCTAssertEqual(ShellLaunch.shell(cwd: nil).restartShell, ["/bin/tcsh", "-f"])
    }

    func test_aMachineWhoseShellIsCsh_startsItWithTheLoginFlagAlone() {
        let machine = ShellMachine.machine("box", MachineFacts(home: nil, shell: ["/bin/csh"], integration: nil))
        let shell = ShellLaunch.shell(cwd: nil, on: machine)
        XCTAssertEqual([shell.command ?? ""] + shell.args, ["/bin/csh", "-l"])
        XCTAssertEqual(shell.restartShell, ["/bin/csh", "-l"])
    }

    func test_aProgramUnderCsh_runsWithoutTheLoginFlag_andExecsTheShellItRestartsWith() {
        withConfig(shell: "/bin/csh")
        let config = ShellLaunch.program("nvim .", cwd: nil)
        XCTAssertEqual(config.command, "/bin/csh")
        XCTAssertEqual(
            config.args, ["-f", "-c", cshLogin + "printf '\\033]2;%s\\007' 'nvim .'; nvim .; exec /bin/csh -l"])
        XCTAssertEqual(config.restartShell, ["/bin/csh", "-l"])
    }

    func test_anAgentUnderCsh_marksItsExitWithStatus() {
        withConfig(shell: "/bin/tcsh")
        XCTAssertEqual(
            ShellLaunch.program("claude", cwd: nil).args.last,
            cshLogin + "printf '\\033]2;%s\\007' 'claude'; printf '\\033]133;C\\007'; claude; "
                + "printf '\\033]133;D;%d\\007' $status; exec /bin/tcsh -l",
            "BSD csh reads no bare $?")
    }

    func test_userShell_prefersConfiguredShell() {
        withConfig(shell: "/usr/local/bin/fish")
        XCTAssertEqual(ShellLaunch.userShell, "/usr/local/bin/fish")
    }
}
