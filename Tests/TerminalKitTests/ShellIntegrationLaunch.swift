import Foundation

@testable import TerminalKit

// The argv and environment a client hands a server so a shell loads libghostty's integration, as Exec would.
struct ShellIntegrationLaunch: Equatable {
    enum Shell: String, CaseIterable { case bash, elvish, fish, nushell, zsh }

    var argv: [String]
    var environment: [String: String]
    var shell: Shell?

    static let features = "path,title"

    static var resourcesDirectory: String? {
        TerminalKitResources.bundle.resourceURL?.appendingPathComponent("ghostty-resources/ghostty").path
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

    static func make(
        argv: [String], inherited: [String: String], resources: String, terminfo: Bool = true
    ) -> ShellIntegrationLaunch {
        var env: [String: String] = ["GHOSTTY_RESOURCES_DIR": resources, "GHOSTTY_SHELL_FEATURES": features]
        if terminfo {
            env["TERM"] = "xterm-ghostty"
            env["TERMINFO"] = ((resources as NSString).deletingLastPathComponent as NSString)
                .appendingPathComponent("terminfo")
        }
        env["COLORTERM"] = "truecolor"
        let plain = ShellIntegrationLaunch(argv: argv, environment: env, shell: nil)
        guard let first = argv.first, let shell = detect(first) else { return plain }
        let integration = (resources as NSString).appendingPathComponent("shell-integration")
        func xdg() {
            env["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] = integration
            env["XDG_DATA_DIRS"] = integration + ":" + (inherited["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share")
        }
        var command = argv
        switch shell {
        case .zsh:
            if let old = inherited["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = old }
            env["ZDOTDIR"] = integration + "/zsh"
        case .elvish, .fish:
            xdg()
        case .nushell:
            if argv.dropFirst().contains(where: { $0 == "--command" || $0 == "--lsp" || isShortWithC($0) }) {
                return plain
            }
            xdg()
            command = [first, "--execute", "use ghostty *"] + argv.dropFirst()
        case .bash:
            var inject = "1"
            var rest: [String] = []
            var rcfile: String?
            var args = argv.dropFirst().makeIterator()
            while let arg = args.next() {
                switch arg {
                case "--posix": return plain
                case "--norc", "--noprofile": inject += " " + arg
                case "--rcfile", "--init-file": rcfile = args.next()
                default:
                    if isShortWithC(arg) { return plain }
                    rest.append(arg)
                }
            }
            if let old = inherited["ENV"] { env["GHOSTTY_BASH_ENV"] = old }
            env["ENV"] = integration + "/bash/ghostty.bash"
            env["GHOSTTY_BASH_INJECT"] = inject
            if let rcfile { env["GHOSTTY_BASH_RCFILE"] = rcfile }
            if inherited["HISTFILE"] == nil, let home = inherited["HOME"] {
                env["HISTFILE"] = home + "/.bash_history"
                env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
            }
            command = [first, "--posix"] + rest
        }
        return ShellIntegrationLaunch(argv: command, environment: env, shell: shell)
    }

    private static func isShortWithC(_ arg: String) -> Bool {
        arg.count > 1 && arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.contains("c")
    }
}
