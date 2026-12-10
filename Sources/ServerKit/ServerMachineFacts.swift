import Foundation

/// What a machine is, as its own server reports it in `hello`. Each is nil from a server too old to say.
public struct ServerMachineFacts: Sendable, Equatable {
    /// Its home folder.
    public let home: String?
    /// Its own shell's argv, as a terminal run with no argv starts it.
    public let shell: [String]?
    /// The folder holding ghostty's `shell-integration/`. Nil until it is installed there.
    public let integration: String?
    /// The folder holding its app's binaries, `zen` among them. Nil when its server is not inside the app.
    public let bin: String?

    public init(home: String?, shell: [String]?, integration: String?, bin: String? = nil) {
        self.home = home
        self.shell = shell
        self.integration = integration
        self.bin = bin
    }

    init(json fields: [String: Any]) {
        func text(_ key: String) -> String? { (fields[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let shell = (fields["shell"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
        self.init(home: text("home"), shell: shell, integration: text("integration"), bin: text("bin"))
    }
}
