import Foundation
import ZenTermCore

/// The `shell` and `shell-args` config keys, which pick the shell a pane starts on the machine whose config holds them.
extension ConfiguredShell {
    /// The argv a pane's shell starts with: the program with its arguments, else a login shell of the program, else
    /// of `accountShell`.
    public func argv(accountShell: String) -> [String] {
        guard let program else { return PaneLaunchScript.loginArgv(accountShell) }
        return arguments.isEmpty ? PaneLaunchScript.loginArgv(program) : [program] + arguments
    }

    /// The shell the config file at `url` names. A missing or unreadable file names none.
    public static func read(_ url: URL) -> ConfiguredShell {
        configuredShell(text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }
}
