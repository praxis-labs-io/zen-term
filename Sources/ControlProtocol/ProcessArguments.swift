/// Reads a program's name and role from its argv, whichever machine it runs on.
public enum ProcessArguments {
    /// The program an argv entry names: its last path part, without the `-` a login shell's argv[0] starts with.
    public static func programName(from argument: String) -> String? {
        let last = argument.split(separator: "/").last.map(String.init) ?? ""
        let name = last.hasPrefix("-") ? String(last.dropFirst()) : last
        return name.isEmpty ? nil : name
    }

    /// The script an interpreter runs, which is the first argument that is not a flag. Nil for any other program.
    public static func scriptName(in arguments: [String]) -> String? {
        guard case .script(let name) = invocation(of: arguments) else { return nil }
        return name
    }

    /// The script's name, else the program's.
    public static func commandName(from arguments: [String]) -> String? {
        scriptName(in: arguments) ?? arguments.first.flatMap(programName(from:))
    }

    /// Whether `arguments` start a shell at a prompt (`zsh`, `nix develop`, `sudo -s`): a prompt too, not a job.
    public static func isInteractiveShell(_ arguments: [String]) -> Bool {
        guard let program = arguments.first.flatMap(programName(from:)),
            shells.contains(withoutVersion(program.lowercased()))
        else { return false }
        return invocation(of: arguments) == .interactive
    }

    private enum Invocation: Equatable {
        case notAnInterpreter
        case script(String)
        case inlineCode
        case interactive
        case unknown
    }

    private static func invocation(of arguments: [String]) -> Invocation {
        guard let program = arguments.first.flatMap(programName(from:)) else { return .notAnInterpreter }
        let interpreter = withoutVersion(program.lowercased())
        guard shells.contains(interpreter) || interpreters.contains(interpreter) else { return .notAnInterpreter }
        let codeLetters = inlineCodeLetters[interpreter] ?? []
        let takesValue = valueFlags[interpreter] ?? []
        var skipsValue = false
        var namesModule = false
        for argument in arguments.dropFirst() {
            if namesModule { return programName(from: argument).map(Invocation.script) ?? .unknown }
            if skipsValue {
                skipsValue = false
                continue
            }
            if argument == "-m", interpreter == "python" {
                namesModule = true
                continue
            }
            if argument == "--" { continue }
            if argument.hasPrefix("--") {
                let flag = String(argument.prefix { $0 != "=" })
                if longInlineCodeFlags.contains(flag) { return .inlineCode }
                skipsValue = takesValue.contains(argument)
                continue
            }
            if argument.hasPrefix("-"), argument.count > 1 {
                if argument.dropFirst().contains(where: codeLetters.contains) { return .inlineCode }
                skipsValue = takesValue.contains(argument)
                continue
            }
            guard argument.contains("/") || argument.contains("."), let name = programName(from: argument) else {
                return .unknown
            }
            return .script(name)
        }
        return .interactive
    }

    /// `program` without a version suffix: `python3.12` runs as `python`.
    public static func withoutVersion(_ program: String) -> String {
        String(program.reversed().drop { $0.isNumber || $0 == "." }.reversed())
    }

    private static let shells: Set<String> = ["bash", "sh", "zsh", "dash", "fish", "ksh", "tcsh", "csh"]

    private static let interpreters: Set<String> = ["python", "node", "ruby", "perl"]

    // `bash -lc` and `node -p` run the code that follows, so no argument names a script.
    private static let inlineCodeLetters: [String: Set<Character>] = [
        "bash": ["c"], "sh": ["c"], "zsh": ["c"], "dash": ["c"], "fish": ["c"], "ksh": ["c"], "tcsh": ["c"],
        "csh": ["c"], "python": ["c"], "perl": ["e", "E"], "ruby": ["e"], "node": ["e", "p"],
    ]

    private static let longInlineCodeFlags: Set<String> = ["--eval", "--print", "--command"]

    // The argument after these is their value (`python -W ignore`, `bash --rcfile`), never the script.
    private static let valueFlags: [String: Set<String>] = [
        "bash": ["-o", "-O", "--rcfile", "--init-file"], "sh": ["-o"], "zsh": ["-o"], "dash": ["-o"],
        "ksh": ["-o"], "fish": ["-C", "--init-command"], "python": ["-W", "-X"], "node": ["-r", "--require"],
        "ruby": ["-I", "-r"],
    ]
}
