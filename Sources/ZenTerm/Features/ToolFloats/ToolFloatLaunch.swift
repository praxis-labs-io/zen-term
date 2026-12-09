import Foundation
import TerminalKit

// How a tool float starts on the machine of the workspace it is called from, and the check that its tool is there.
enum ToolFloatLaunch {
    private static let lookupTimeout: TimeInterval = 30

    static func config(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine) -> TerminalSurfaceConfig {
        guard !spec.command.isEmpty else { return ShellLaunch.shell(cwd: cwd, on: machine) }
        let argv = loginShell(running: spec.command, on: machine)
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

    // `installed` nil is a machine the check could not reach, which a Git probe there would misread as no repository.
    static func outcome(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine, repoRoot: URL?, installed: Bool?)
        -> Outcome
    {
        if installed == false, let name = machine.name, let program = program(in: spec.command) {
            return .missingTool(
                missingToast(program: URL(fileURLWithPath: program).lastPathComponent, machine: MachineNames.name(name))
            )
        }
        if spec.requiresGitRepo, repoRoot == nil, installed != nil {
            return .notRepo(spec.gitGuardToast(pinned: machine.name == nil))
        }
        return .open(anchor: anchor(spec, cwd: cwd, repoRoot: repoRoot))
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

    // The check runs in the same interactive login shell as the float, so both read the files that set PATH.
    static func lookup(_ command: String, on machine: ShellMachine) -> [String]? {
        program(in: command).map { loginShell(running: "command -v \($0)", on: machine) }
    }

    // A word the shell would expand, such as `~/bin/x`, is left to the run, which shows its own error.
    nonisolated private static func isPlain(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "-_./+@%:,".contains(character))
    }

    private static func loginShell(running command: String, on machine: ShellMachine) -> [String] {
        let argv = machine.shellArgv
        guard argv == ShellMachine.unreportedShell else { return [argv[0], "-l", "-i", "-c", command] }
        let exec = #"exec "${SHELL:-/bin/sh}" -l -i -c "# + ShellLaunch.singleQuoted(command, for: "/bin/sh")
        return ["/bin/sh", "-c", exec]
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
