import Foundation
import ServerKit
import TerminalKit
import WorktreeKit
import ZenTermCore

enum ShellLaunch {
    static var userShell: String {
        GeneralConfig.current.shell ?? ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    }

    static var defaultCWD: URL { FileManager.default.homeDirectoryForCurrentUser }

    static func newSessionCWD(focused: URL?, configured: URL? = nil) -> URL? {
        let config = GeneralConfig.current
        if config.tabStartsInWorkspace, let configured { return configured }
        return config.tabInheritCwd ? focused : nil
    }

    static func shell(cwd: URL?, env: [String: String] = [:], on machine: ShellMachine = .thisMac)
        -> TerminalSurfaceConfig
    {
        let argv = machine.shellArgv
        let named = machine.namesShell
        return TerminalSurfaceConfig(
            command: named ? argv[0] : nil, args: named ? Array(argv.dropFirst()) : [],
            workingDirectory: cwd ?? machine.home, environment: env, fontSize: SessionFontSize.points,
            theme: Theme.current.terminal, behavior: GeneralConfig.current.terminalBehavior, restartShell: argv,
            machine: machine.name)
    }

    // A server terminal needs an argv, so a config left to libghostty's login shell names the user's shell.
    static func resolvingShell(_ config: TerminalSurfaceConfig) -> TerminalSurfaceConfig {
        guard config.command == nil else { return config }
        let argv = config.restartShell ?? ShellMachine.thisMac.shellArgv
        var resolved = config
        resolved.command = argv[0]
        resolved.args = Array(argv.dropFirst())
        return resolved
    }

    static func program(
        _ command: String, cwd: URL?, env: [String: String] = [:], on machine: ShellMachine = .thisMac
    ) -> TerminalSurfaceConfig {
        let shellArgv = machine.shellArgv
        let onMac = if case .machine(_, let facts) = machine { facts.isMac } else { true }
        let argv = PaneLaunchScript.argv(
            running: command, in: shellArgv, closesOnExit: false, marksExit: isAgent(command), onMac: onMac)
        return TerminalSurfaceConfig(
            command: argv[0],
            args: Array(argv.dropFirst()),
            workingDirectory: cwd ?? machine.home,
            environment: env,
            fontSize: SessionFontSize.points,
            theme: Theme.current.terminal,
            behavior: GeneralConfig.current.terminalBehavior,
            restartsWhenLost: true,
            restartShell: shellArgv,
            machine: machine.name
        )
    }

    // Only an agent's or a run pane's exit is tracked, and marking every program would toast when nvim quits.
    private static func isAgent(_ command: String) -> Bool {
        AgentRoster.agentName(launching: command, listed: GeneralConfig.current.agents) != nil
    }
}
