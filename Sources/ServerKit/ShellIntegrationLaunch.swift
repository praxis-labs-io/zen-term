import Foundation

/// The argv and environment that let a shell a server starts load ghostty's shell integration and find ghostty's
/// terminfo on that server's machine, as libghostty gives a shell it starts itself.
public struct ShellIntegrationLaunch: Equatable, Sendable {
    public enum Shell: String, CaseIterable, Sendable { case bash, elvish, fish, nushell, zsh }

    public let argv: [String]
    /// Variables to set over the machine's own. A caller's own variables go over these, as a surface's do.
    public let environment: [String: String]
    /// Nil when the shell is unknown or its arguments rule integration out: the program runs unchanged.
    public let shell: Shell?

    /// `thisMac` is this Mac's environment, which its server inherited from the app: the integration extends its values
    /// and puts `appBin`, the folder of this Mac's ZenTerm binaries, on its `PATH`. Nil on any other machine, whose
    /// environment is unknown here, so the integration extends the defaults and trusts the folders its server reports.
    /// That server puts its `bin` on `PATH`.
    public init(argv: [String], on machine: MachineFacts, thisMac: [String: String]?, appBin: String?) {
        let inherited = thisMac ?? [:]
        var env: [String: String] = [:]
        if let path = thisMac?["PATH"], let bin = appBin {
            env["GHOSTTY_BIN_DIR"] = bin
            env["PATH"] = Self.appending(bin, to: path)
        }
        if thisMac == nil, let bin = machine.bin { env["GHOSTTY_BIN_DIR"] = bin }
        guard let resources = machine.integration else {
            self.init(argv: argv, environment: env, shell: nil)
            return
        }
        env.merge(Self.terminalEnvironment(inherited: inherited, resources: resources)) { $1 }
        let integration = resources + "/shell-integration"
        let exists: (String) -> Bool = { thisMac == nil || FileManager.default.fileExists(atPath: $0) }
        var command: [String]?
        let shell = argv.first.flatMap(Self.detect)
        switch shell {
        case .zsh:
            if let old = inherited["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = old }
            guard exists(integration + "/zsh") else { break }
            env["ZDOTDIR"] = integration + "/zsh"
            command = argv
        case .elvish, .fish:
            guard exists(integration) else { break }
            Self.prependDataDirectory(integration, to: &env)
            command = argv
        case .nushell:
            guard exists(integration) else { break }
            Self.prependDataDirectory(integration, to: &env)
            command = Self.nushellCommand(argv)
        case .bash:
            guard exists(integration + "/bash/ghostty.bash") else { break }
            command = Self.bashCommand(
                argv, inherited: inherited, home: machine.home, integration: integration, env: &env)
        case nil:
            break
        }
        self.init(argv: command ?? argv, environment: env, shell: command == nil ? nil : shell)
    }

    /// Shell text that restages the integration for `shell` before a `-c` command `exec`s it, or empty when it needs none.
    public static func rearmScript(for shell: String) -> String {
        guard detect(shell) == .zsh else { return "" }
        return "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
            + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
            + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; "
    }

    // libghostty's value for the config writer's `shell-integration-features = no-cursor`.
    static let features = "path,title"

    private init(argv: [String], environment: [String: String], shell: Shell?) {
        self.argv = argv
        self.environment = environment
        self.shell = shell
    }

    static func detect(_ executable: String) -> Shell? {
        switch (executable as NSString).lastPathComponent {
        case "bash": executable == "/bin/bash" ? nil : .bash
        case "elvish": .elvish
        case "fish": .fish
        case "nu": .nushell
        case "zsh": .zsh
        default: nil
        }
    }

    private static func terminalEnvironment(inherited: [String: String], resources: String) -> [String: String] {
        let parent = (resources as NSString).deletingLastPathComponent
        let dataDirectories = inherited["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
        return [
            "GHOSTTY_RESOURCES_DIR": resources,
            "GHOSTTY_SHELL_FEATURES": features,
            "TERM": "xterm-ghostty",
            "TERMINFO": parent + "/terminfo",
            "COLORTERM": "truecolor",
            "XDG_DATA_DIRS": appending(resources + "/..", to: dataDirectories),
            "MANPATH": (inherited["MANPATH"] ?? "") + ":" + resources + "/../man",
        ]
    }

    // The running executable's real folder, as libghostty reads it to set GHOSTTY_BIN_DIR.
    /// The folder of the running program's executable, with links resolved.
    public static var executableDirectory: String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var raw = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&raw, &size) == 0, let real = realpath(raw, nil) else { return nil }
        defer { free(real) }
        return (String(cString: real) as NSString).deletingLastPathComponent
    }

    private static func appending(_ value: String, to current: String) -> String {
        current.isEmpty ? value : current + ":" + value
    }

    private static func prependDataDirectory(_ integration: String, to env: inout [String: String]) {
        env["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] = integration
        let current = env["XDG_DATA_DIRS"] ?? ""
        env["XDG_DATA_DIRS"] = current.isEmpty ? integration : integration + ":" + current
    }

    private static func nushellCommand(_ argv: [String]) -> [String]? {
        var command = [argv[0], "--execute", "use ghostty *"]
        var rest = argv.dropFirst()[...]
        while let arg = rest.popFirst() {
            if arg == "--command" || arg == "--lsp" || isShortOptionWithC(arg) { return nil }
            command.append(arg)
            if arg == "-" || arg == "--" {
                command += rest
                break
            }
        }
        return command
    }

    private static func bashCommand(
        _ argv: [String], inherited: [String: String], home: String?, integration: String,
        env: inout [String: String]
    ) -> [String]? {
        var command = [argv[0], "--posix"]
        var inject = "1"
        var rcfile: String?
        var rest = argv.dropFirst()[...]
        while let arg = rest.popFirst() {
            switch arg {
            case "--posix":
                return nil
            case "--norc", "--noprofile":
                inject += " " + arg
            case "--rcfile", "--init-file":
                rcfile = rest.popFirst()
            case "-", "--":
                command += [arg] + rest
                rest = []
            default:
                if isShortOptionWithC(arg) { return nil }
                command.append(arg)
            }
        }
        if let old = inherited["ENV"] { env["GHOSTTY_BASH_ENV"] = old }
        env["ENV"] = integration + "/bash/ghostty.bash"
        env["GHOSTTY_BASH_INJECT"] = inject
        if let rcfile { env["GHOSTTY_BASH_RCFILE"] = rcfile }
        if inherited["HISTFILE"] == nil, let home {
            env["HISTFILE"] = home + "/.bash_history"
            env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
        }
        return command
    }

    private static func isShortOptionWithC(_ arg: String) -> Bool {
        arg.count > 1 && arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.contains("c")
    }
}
