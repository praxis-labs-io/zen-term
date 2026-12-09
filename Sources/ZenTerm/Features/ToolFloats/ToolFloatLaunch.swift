import Foundation
import TerminalKit

// How a tool float starts on the machine of the workspace it is called from, and the check that its tool is there.
enum ToolFloatLaunch {
    private static let lookupTimeout: TimeInterval = 30

    static func config(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine) -> TerminalSurfaceConfig {
        guard !spec.command.isEmpty else { return ShellLaunch.shell(cwd: cwd, on: machine) }
        return TerminalSurfaceConfig(
            command: machine.shellArgv[0], args: ["-l", "-i", "-c", spec.command],
            workingDirectory: cwd ?? machine.home, fontSize: SessionFontSize.points, theme: Theme.current.terminal,
            behavior: GeneralConfig.current.terminalBehavior, restartsWhenLost: false, machine: machine.name)
    }

    enum Outcome: Equatable {
        case open(anchor: URL?)
        case notRepo(ToastContent)
        case missingTool(ToastContent)
    }

    // `installed` nil is a check that could not run, which must not read as missing: the run then shows its error.
    static func outcome(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine, repoRoot: URL?, installed: Bool?)
        -> Outcome
    {
        if installed == false, let name = machine.name, let program = AgentRoster.program(of: spec.command) {
            return .missingTool(missingToast(program: program, machine: name))
        }
        if spec.requiresGitRepo, repoRoot == nil { return .notRepo(spec.gitGuardToast) }
        return .open(anchor: spec.persist == .directory ? (repoRoot ?? cwd?.standardizedFileURL) : nil)
    }

    // A login shell reads the profile that puts the tool on PATH, as the float's own run does.
    static func lookup(_ command: String, on machine: ShellMachine) -> [String] {
        let argv = machine.shellArgv
        let program = command.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? command
        let check = "command -v \(ShellLaunch.singleQuoted(program, for: argv[0]))"
        guard argv == ShellMachine.unreportedShell else { return [argv[0], "-l", "-c", check] }
        return ["/bin/sh", "-c", #"exec "${SHELL:-/bin/sh}" -l -c "# + ShellLaunch.singleQuoted(check, for: "/bin/sh")]
    }

    // Nil when the check could not run. Only another machine is checked: this Mac's run shows its own error.
    static func isInstalled(_ command: String, on machine: ShellMachine, completion: @escaping (Bool?) -> Void) {
        guard let name = machine.name, !command.isEmpty else { return completion(true) }
        let argv = lookup(command, on: machine)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = MachineCommand.run(argv, in: nil, on: .remote(name), timeout: lookupTimeout)
            let installed: Bool? =
                switch result {
                case .success(let output): output.status == 0
                case .failure: nil
                }
            DispatchQueue.main.async { completion(installed) }
        }
    }

    private static func missingToast(program: String, machine: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "\(program) Isn't on \(machine)",
            message: "Install it on \(machine) to use it in this workspace.")
    }
}
