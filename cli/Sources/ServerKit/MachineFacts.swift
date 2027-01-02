import Foundation
import ZenTermCore

extension MachineFacts {
    /// The argv a pane's shell starts with there: its configured shell as `ConfiguredShell` reads it on this Mac,
    /// else a login shell of the one it reports, else the account's own by `$SHELL`.
    public var shellArgv: [String] {
        if let configured = configuredShell, let program = configured.first {
            return ConfiguredShell(program: program, arguments: Array(configured.dropFirst())).argv(
                accountShell: program)
        }
        return shell?.first.map { PaneLaunchScript.loginArgv($0) } ?? PaneLaunchScript.unreportedLoginShell
    }

    /// The facts a machine's server reports.
    public init(reported facts: ServerMachineFacts) {
        self.init(
            home: facts.home, shell: facts.shell, integration: facts.integration, bin: facts.bin,
            configuredShell: facts.configuredShell, os: facts.os, terminfo: facts.terminfo)
    }
}
