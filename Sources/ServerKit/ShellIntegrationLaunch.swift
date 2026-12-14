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
        if !machine.isMac { env["TERMINFO"] = machine.terminfo }
        guard let resources = machine.integration else {
            self.init(argv: argv, environment: env, shell: nil)
            return
        }
        if machine.isMac { env["TERMINFO"] = (resources as NSString).deletingLastPathComponent + "/terminfo" }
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
            if !machine.isMac {
                let script = Self.bashReexec(argv, onMac: false) { PaneLaunchScript.singleQuoted($0, for: "/bin/sh") }
                command = script.map { ["/bin/sh", "-c", $0] }
                break
            }
            let startup = resources + "/" + Self.bashIntegration
            guard exists(startup), let bash = Self.bashCommand(argv, onMac: true, env: &env) else { break }
            env["GHOSTTY_BASH_ENV"] = inherited["ENV"]
            env["ENV"] = startup
            if inherited["HISTFILE"] == nil, let home = machine.home {
                env["HISTFILE"] = home + "/.bash_history"
                env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
            }
            command = bash
        case nil:
            break
        }
        self.init(argv: command ?? argv, environment: env, shell: command == nil ? nil : shell)
    }

    /// The end of a `-c` launch script: shell text that `exec`s `shellArgv`, restaging bash's, zsh's, nu's and elvish's
    /// integration, which the script's shell did not pass on. `word` quotes an argument for the script's shell, which is
    /// zsh for zsh and reads sh for nu and elvish, as `PaneLaunchScript` picks it.
    public static func reexec(_ shellArgv: [String], onMac: Bool, quoting word: (String) -> String) -> String {
        func exec(_ argv: [String]) -> String { "exec " + argv.map(word).joined(separator: " ") }
        switch shellArgv.first.flatMap(detect) {
        case .zsh:
            return "if [[ -n \"$GHOSTTY_RESOURCES_DIR\" ]]; then "
                + "if [[ -n \"${ZDOTDIR+X}\" ]]; then export GHOSTTY_ZSH_ZDOTDIR=\"$ZDOTDIR\"; fi; "
                + "export ZDOTDIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration/zsh\"; fi; " + exec(shellArgv)
        case .elvish:
            return dataDirectoryRestage(then: exec(shellArgv)) + exec(shellArgv)
        case .nushell:
            return dataDirectoryRestage(then: exec(nushellCommand(shellArgv) ?? shellArgv)) + exec(shellArgv)
        case .bash:
            return bashReexec(shellArgv, onMac: onMac, quoting: word) ?? exec(shellArgv)
        case .fish, nil:
            return exec(shellArgv)
        }
    }

    // The sh form of `prependDataDirectory`, where the script's machine has the integration.
    private static func dataDirectoryRestage(then exec: String) -> String {
        "if [ -n \"${GHOSTTY_RESOURCES_DIR-}\" ] && [ -d \"$GHOSTTY_RESOURCES_DIR/shell-integration\" ]; then "
            + "export GHOSTTY_SHELL_INTEGRATION_XDG_DIR=\"$GHOSTTY_RESOURCES_DIR/shell-integration\"; "
            + "export XDG_DATA_DIRS=\"$GHOSTTY_SHELL_INTEGRATION_XDG_DIR${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}\"; "
            + "\(exec); fi; "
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
        case "bash": .bash
        case "elvish": .elvish
        case "fish": .fish
        case "nu": .nushell
        case "zsh": .zsh
        default: nil
        }
    }

    private static func terminalEnvironment(inherited: [String: String], resources: String) -> [String: String] {
        let dataDirectories = inherited["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
        return [
            "GHOSTTY_RESOURCES_DIR": resources,
            "GHOSTTY_SHELL_FEATURES": features,
            "TERM": "xterm-256color",
            "COLORTERM": "truecolor",
            "XDG_DATA_DIRS": appending(resources + "/..", to: dataDirectories),
            "MANPATH": (inherited["MANPATH"] ?? "") + ":" + resources + "/../man",
        ]
    }

    #if canImport(Darwin)
        /// The folder of the running program's executable, with links resolved, as libghostty reads it for
        /// `GHOSTTY_BIN_DIR`.
        public static var executableDirectory: String? {
            var size: UInt32 = 0
            _ = _NSGetExecutablePath(nil, &size)
            var raw = [CChar](repeating: 0, count: Int(size))
            guard _NSGetExecutablePath(&raw, &size) == 0, let real = realpath(raw, nil) else { return nil }
            defer { free(real) }
            return (String(cString: real) as NSString).deletingLastPathComponent
        }
    #endif

    /// The variables of `environment`, inherited from a ZenTerm pane, to overwrite so that no colon-separated list in
    /// it, such as `PATH` or a version manager's saved copy of it, names the binaries folder of the ZenTerm that ran
    /// the pane, and `GHOSTTY_BIN_DIR` names `own`. Empty when that folder is `own` or unset.
    public static func environmentWithoutLaunchingApp(
        in environment: [String: String], own: String?
    ) -> [String: String] {
        guard let outer = environment["GHOSTTY_BIN_DIR"], !outer.isEmpty, outer != own else { return [:] }
        var changed = environment.compactMapValues { value in
            let entries = value.split(separator: ":", omittingEmptySubsequences: false)
            let kept = entries.filter { $0 != outer }
            return kept.count == entries.count || kept.isEmpty ? nil : kept.joined(separator: ":")
        }
        changed["GHOSTTY_BIN_DIR"] = own
        return changed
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

    private static let bashIntegration = "shell-integration/bash/ghostty.bash"

    private static func bashReexec(_ argv: [String], onMac: Bool, quoting word: (String) -> String) -> String? {
        var env: [String: String] = [:]
        guard let bash = bashCommand(argv, onMac: onMac, env: &env) else { return nil }
        let startup = #""$GHOSTTY_RESOURCES_DIR/\#(bashIntegration)""#
        let exports = env.sorted { $0.key < $1.key }.map { "export \($0.key)=\(word($0.value)); " }.joined()
        let history =
            #"if ! command printenv HISTFILE >/dev/null; then export HISTFILE="${HISTFILE-$HOME/.bash_history}"; "#
            + "export GHOSTTY_BASH_UNEXPORT_HISTFILE=1; fi; "
        return "if [ -n \"${GHOSTTY_RESOURCES_DIR-}\" ] && [ -f \(startup) ] && [ -r \(startup) ]; then "
            + #"export GHOSTTY_BASH_ENV="${ENV-}"; "# + "export ENV=\(startup); "
            + history + exports + "exec \(bash.map(word).joined(separator: " ")); fi; "
            + "exec \(argv.map(word).joined(separator: " "))"
    }

    private static func bashCommand(_ argv: [String], onMac: Bool, env: inout [String: String]) -> [String]? {
        guard !(onMac && argv[0] == "/bin/bash") else { return nil }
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
        env["GHOSTTY_BASH_INJECT"] = inject
        if let rcfile { env["GHOSTTY_BASH_RCFILE"] = rcfile }
        return command
    }

    private static func isShortOptionWithC(_ arg: String) -> Bool {
        arg.count > 1 && arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.contains("c")
    }
}
