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

    // `installed` nil is a check that could not run, which must not read as missing: the run then shows its error.
    static func outcome(_ spec: ToolFloat, cwd: URL?, on machine: ShellMachine, repoRoot: URL?, installed: Bool?)
        -> Outcome
    {
        if installed == false, let name = machine.name, let program = program(in: spec.command) {
            return .missingTool(missingToast(program: URL(fileURLWithPath: program).lastPathComponent, machine: name))
        }
        if spec.requiresGitRepo, repoRoot == nil { return .notRepo(spec.gitGuardToast) }
        return .open(anchor: spec.persist == .directory ? (repoRoot ?? cwd?.standardizedFileURL) : nil)
    }

    // A leading `NAME=value` sets the tool's environment, so the program is the first word that is not one.
    static func program(in command: String) -> String? {
        command.split(whereSeparator: \.isWhitespace).first { !$0.contains("=") }.map(String.init)
    }

    // The check runs in the same interactive login shell as the float, so both read the files that set PATH.
    static func lookup(_ command: String, on machine: ShellMachine) -> [String]? {
        guard let program = program(in: command), program.allSatisfy(isPlain) else { return nil }
        return loginShell(running: "command -v \(program)", on: machine)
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

    // Only another machine is checked: this Mac's run shows its own error.
    static func isInstalled(_ command: String, on machine: ShellMachine, completion: @escaping (Bool?) -> Void) {
        guard let name = machine.name, !command.isEmpty else { return completion(true) }
        guard let argv = lookup(command, on: machine) else { return completion(nil) }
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
