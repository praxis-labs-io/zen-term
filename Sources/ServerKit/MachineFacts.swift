import Foundation

/// What a terminal's launch takes from the machine it runs on, as that machine's server reports it.
public struct MachineFacts: Equatable, Sendable {
    /// Its home folder.
    public var home: String?
    /// Its own login shell's argv.
    public var shell: [String]?
    /// The folder holding ghostty's `shell-integration/`. Nil runs its shells plain, with no prompt marks.
    public var integration: String?
    /// The folder holding its app's binaries, `zen` among them. Nil when its server is not inside the app.
    public var bin: String?

    /// The argv that starts its login shell: the one it reports, else the account's own by `$SHELL`.
    public var loginShell: [String] {
        shell?.first.map { PaneLaunchScript.loginArgv($0) } ?? PaneLaunchScript.unreportedLoginShell
    }

    public init(home: String?, shell: [String]?, integration: String?, bin: String? = nil) {
        self.home = home
        self.shell = shell
        self.integration = integration
        self.bin = bin
    }
}
