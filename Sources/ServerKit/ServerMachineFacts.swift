import Foundation

/// What a machine is, as its own server reports it in `hello`. Each is nil from a server too old to say.
public struct ServerMachineFacts: Sendable, Equatable {
    /// Its home folder.
    public let home: String?
    /// Its own shell's argv, as a terminal run with no argv starts it.
    public let shell: [String]?
    /// Its ZenTerm config's `shell` key followed by its `shell-args`. Nil when that config names no shell.
    public let configuredShell: [String]?
    /// The folder holding ghostty's `shell-integration/`. Nil until it is installed there.
    public let integration: String?
    /// The folder holding its app's binaries, `zen` among them. Nil when its server is not inside the app.
    public let bin: String?
    /// Its OS as Rust names it: `macos`, `linux`.
    public let os: String?
    /// The folder holding its compiled `xterm-ghostty` terminfo entry. Nil when it holds none.
    public let terminfo: String?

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

    init(json fields: [String: Any]) {
        func text(_ key: String) -> String? { (fields[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func argv(_ key: String) -> [String]? { (fields[key] as? [String]).flatMap { $0.isEmpty ? nil : $0 } }
        self.init(
            home: text("home"), shell: argv("shell"), integration: text("integration"), bin: text("bin"),
            configuredShell: argv("configured_shell"), os: text("os"), terminfo: text("terminfo"))
    }
}
