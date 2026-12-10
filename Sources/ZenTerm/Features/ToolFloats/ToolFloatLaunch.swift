import Foundation
import ServerKit
import TerminalKit

// How a tool float starts on the machine of the workspace it is called from, and the check that its tool is there.
enum ToolFloatLaunch {
    private static let lookupTimeout: TimeInterval = 30

    static func config(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine) -> TerminalSurfaceConfig {
        guard !spec.command.isEmpty else { return ShellLaunch.shell(cwd: cwd, on: machine) }
        let argv = loginShell(running: { _ in spec.command }, on: machine)
        return TerminalSurfaceConfig(
            command: argv[0], args: Array(argv.dropFirst()),
            workingDirectory: cwd ?? machine.home, fontSize: SessionFontSize.points, theme: Theme.current.terminal,
            behavior: GeneralConfig.current.terminalBehavior, restartsWhenLost: false, machine: machine.name)
    }

    enum Outcome: Equatable {
        case open(anchor: URL?)
        case notRepo(ToastContent)
        case missingTool(ToastContent)
    }

    // A Git probe that could not run opens the float, so its run shows why, such as a machine out of reach.
    static func outcome(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine, repo: GitRepo.Probe, installed: Bool?)
        -> Outcome
    {
        if installed == false, let name = machine.name, let program = program(in: spec.command) {
            return .missingTool(
                missingToast(program: URL(fileURLWithPath: program).lastPathComponent, machine: MachineNames.name(name))
            )
        }
        if spec.requiresGitRepo, case .notARepo = repo {
            return .notRepo(spec.gitGuardToast(pinned: machine.name == nil))
        }
        return .open(anchor: anchor(spec, cwd: cwd, repoRoot: repo.facts?.root))
    }

    static func anchor(_ spec: ToolFloat, cwd: URL?, repoRoot: URL?) -> URL? {
        spec.persist == .directory ? (repoRoot ?? cwd?.standardizedFileURL) : nil
    }

    // Nil for a command that sets its own environment, such as `PATH=`, or whose program the shell must read.
    static func program(in command: String) -> String? {
        guard let word = command.split(whereSeparator: \.isWhitespace).first, word.allSatisfy(isPlain),
            word.first != "-"
        else { return nil }
        return String(word)
    }

    // The check runs in the same login shell as the float, so both read the files that set PATH. tcsh has no `command`.
    static func lookup(_ command: String, on machine: ShellMachine) -> [String]? {
        program(in: command).map { program in
            loginShell(running: { csh in "\(csh ? "which" : "command -v") \(program)" }, on: machine)
        }
    }

    // A word the shell would expand, such as `~/bin/x`, is left to the run, which shows its own error.
    nonisolated private static func isPlain(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "-_./+@%:,".contains(character))
    }

    // The command is per shell family, since a machine that reports no shell is known only once `$SHELL` is read there.
    private static func loginShell(running command: (_ csh: Bool) -> String, on machine: ShellMachine) -> [String] {
        let argv = machine.shellArgv
        guard argv == PaneLaunchScript.unreportedLoginShell else {
            return PaneLaunchScript.loginArgv(argv[0], running: command(PaneLaunchScript.isCsh(argv[0])))
        }
        let csh = PaneLaunchScript.loginArgv("csh", running: command(true))
        let other = PaneLaunchScript.loginArgv("sh", running: command(false))
        return ["/bin/sh", "-c", PaneLaunchScript.bySHELL(csh: arguments(csh), other: arguments(other))]
    }

    private static func arguments(_ argv: [String]) -> String {
        (argv.dropFirst().dropLast() + [PaneLaunchScript.singleQuoted(argv.last ?? "", for: "/bin/sh")])
            .joined(separator: " ")
    }

    // Checked only on another machine, in the float's folder; a command the shell must read is left to the run.
    static func isInstalled(
        _ command: String, in folder: URL?, on machine: ShellMachine, completion: @escaping (Bool?) -> Void
    ) {
        guard let name = machine.name, let argv = lookup(command, on: machine) else { return completion(true) }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = MachineCommand.run(argv, in: folder, on: .remote(name), timeout: lookupTimeout)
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
