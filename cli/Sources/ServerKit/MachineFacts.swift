import Foundation
import ZenTermCore

/// What a terminal's launch takes from the machine it runs on, as that machine's server reports it.
public struct MachineFacts: Equatable, Sendable {
    /// Its home folder.
    public var home: String?
    /// Its own login shell's argv.
    public var shell: [String]?
    /// Its ZenTerm config's `shell` key followed by its `shell-args`. Nil when that config names no shell.
    public var configuredShell: [String]?
    /// The folder holding ghostty's `shell-integration/`. Nil runs its shells plain, with no prompt marks.
    public var integration: String?
    /// The folder holding its app's binaries, `zen` among them. Nil when its server is not inside the app.
    public var bin: String?
    /// Its OS as Rust names it: `macos`, `linux`. Nil from a server too old to say, which runs only on a Mac.
    public var os: String?
    /// The folder holding its compiled `xterm-ghostty` terminfo entry. Nil when it holds none.
    public var terminfo: String?

    /// The argv a pane's shell starts with there: its configured shell as `ConfiguredShell` reads it on this Mac,
    /// else a login shell of the one it reports, else the account's own by `$SHELL`.
    public var shellArgv: [String] {
        if let configured = configuredShell, let program = configured.first {
            return ConfiguredShell(program: program, arguments: Array(configured.dropFirst())).argv(
                accountShell: program)
        }
        return shell?.first.map { PaneLaunchScript.loginArgv($0) } ?? PaneLaunchScript.unreportedLoginShell
    }

    public init(
        home: String?, shell: [String]?, integration: String?, bin: String? = nil, configuredShell: [String]? = nil,
        os: String? = nil, terminfo: String? = nil
    ) {
        self.home = home
        self.shell = shell
        self.configuredShell = configuredShell
        self.integration = integration
        self.bin = bin
        self.os = os
        self.terminfo = terminfo
    }

    /// The facts a machine's server reports.
    public init(reported facts: ServerMachineFacts) {
        self.init(
            home: facts.home, shell: facts.shell, integration: facts.integration, bin: facts.bin,
            configuredShell: facts.configuredShell, os: facts.os, terminfo: facts.terminfo)
    }

    public var isMac: Bool { os == nil || os == "macos" }
}
