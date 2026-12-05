import Foundation

/// The argv and environment that let a shell another process starts on this Mac load libghostty's shell
/// integration. TERM is xterm-ghostty with the bundled terminfo unless `term` names another.
/// The paths point into this app's bundle, so they are wrong on any other machine.
public struct ShellIntegrationLaunch: Equatable, Sendable {
    public enum Shell: String, CaseIterable, Sendable { case bash, elvish, fish, nushell, zsh }

    /// TERM when a surface does not name one.
    public static let defaultTerm = "xterm-ghostty"

    /// The terminfo database ncurses ships, used when TERM is not xterm-ghostty.
    static let systemTerminfo = "/usr/share/terminfo"

    public let argv: [String]
    /// Variables to set over `inherited`. A caller's own variables go over these, as a surface's do.
    public let environment: [String: String]
    /// Nil when the shell is unknown or its arguments rule integration out: the program runs unchanged.
    public let shell: Shell?

    /// `inherited` is the environment the program starts from before `environment` is applied.
    public init(argv: [String], inherited: [String: String], term: String = defaultTerm) {
        self.init(
            argv: argv, inherited: inherited, resources: TerminalKitResources.ghosttyResourcesPath, term: term)
    }

    // libghostty's value for the config writer's `shell-integration-features = no-cursor`.
    static let features = "path,title"

    init(argv: [String], inherited: [String: String], resources: String?, term: String = defaultTerm) {
        guard let resources else {
            self.init(argv: argv, environment: [:], shell: nil)
            return
        }
        var env = Self.terminalEnvironment(term: term, inherited: inherited, resources: resources)
        let integration = resources + "/shell-integration"
        var command: [String]?
        let shell = argv.first.flatMap(Self.detect)
        switch shell {
        case .zsh:
            if let old = inherited["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = old }
            guard Self.exists(integration + "/zsh") else { break }
            env["ZDOTDIR"] = integration + "/zsh"
            command = argv
        case .elvish, .fish:
            guard Self.exists(integration) else { break }
            Self.prependDataDirectory(integration, to: &env)
            command = argv
        case .nushell:
            guard Self.exists(integration) else { break }
            Self.prependDataDirectory(integration, to: &env)
            command = Self.nushellCommand(argv)
        case .bash:
            command = Self.bashCommand(argv, inherited: inherited, integration: integration, env: &env)
        case nil:
            break
        }
        self.init(argv: command ?? argv, environment: env, shell: command == nil ? nil : shell)
    }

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

    static func applyingTerm(
        _ term: String, to environment: [String: String], inherited: [String: String], resources: String?
    ) -> [String: String] {
        guard let resources else { return environment }
        let effective = environment["TERM"] ?? term
        var merged = environment
        let additions = termVariables(term: effective, inherited: inherited, resources: resources)
        for (key, value) in additions where merged[key] == nil {
            merged[key] = value
        }
        return merged
    }

    private static func terminalEnvironment(
        term: String, inherited: [String: String], resources: String
    ) -> [String: String] {
        let dataDirectories = inherited["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
        var env = [
            "GHOSTTY_RESOURCES_DIR": resources,
            "GHOSTTY_SHELL_FEATURES": features,
            "COLORTERM": "truecolor",
            "XDG_DATA_DIRS": appending(resources + "/..", to: dataDirectories),
            "MANPATH": (inherited["MANPATH"] ?? "") + ":" + resources + "/../man",
        ]
        for (key, value) in termVariables(term: term, inherited: inherited, resources: resources) {
            env[key] = value
        }
        if let bin = executableDirectory {
            env["GHOSTTY_BIN_DIR"] = bin
            env["PATH"] = appending(bin, to: inherited["PATH"] ?? "")
        }
        return env
    }

    private static func termVariables(
        term: String, inherited: [String: String], resources: String
    ) -> [String: String] {
        var env = ["TERM": term]
        if term == defaultTerm {
            let parent = (resources as NSString).deletingLastPathComponent
            env["TERMINFO"] = parent + "/terminfo"
        } else {
            env["TERMINFO"] = systemTerminfo
            env["TERMINFO_DIRS"] = terminfoDirectories(inherited["TERMINFO_DIRS"])
        }
        return env
    }

    private static func terminfoDirectories(_ existing: String?) -> String {
        guard let existing, !existing.isEmpty else { return systemTerminfo }
        let listed = existing.split(separator: ":", omittingEmptySubsequences: false)
        if listed.contains(where: { $0 == systemTerminfo }) { return existing }
        return existing + ":" + systemTerminfo
    }

    // The running executable's real folder, as libghostty reads it to set GHOSTTY_BIN_DIR.
    static var executableDirectory: String? {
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
        _ argv: [String], inherited: [String: String], integration: String, env: inout [String: String]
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
        guard exists(integration + "/bash/ghostty.bash") else { return nil }
        if let old = inherited["ENV"] { env["GHOSTTY_BASH_ENV"] = old }
        env["ENV"] = integration + "/bash/ghostty.bash"
        env["GHOSTTY_BASH_INJECT"] = inject
        if let rcfile { env["GHOSTTY_BASH_RCFILE"] = rcfile }
        if inherited["HISTFILE"] == nil {
            env["HISTFILE"] = (inherited["HOME"] ?? NSHomeDirectory()) + "/.bash_history"
            env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
        }
        return command
    }

    private static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    private static func isShortOptionWithC(_ arg: String) -> Bool {
        arg.count > 1 && arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.contains("c")
    }
}
