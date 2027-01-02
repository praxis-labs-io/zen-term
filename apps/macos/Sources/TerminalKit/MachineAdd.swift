import Foundation

/// Adding a machine by its ssh target. The server names it from the target's host when `name` is nil.
public struct MachineAdd: Sendable, Equatable {
    public let target: String
    public let name: String?
    /// Copies this Mac's server there first when it has none or one too old, without asking.
    public let installs: Bool

    public init(target: String, name: String? = nil, installs: Bool = false) {
        self.target = target
        self.name = name
        self.installs = installs
    }

    func arguments(session: String?) -> [String] {
        ["add", target] + (name.map { ["--name", $0.lowercased()] } ?? []) + (session.map { ["--session", $0] } ?? [])
            + ["--askpass"] + (installs ? ["--install"] : []) + ["--json"]
    }

    /// The target as the server stores it: `user@host:port` becomes `ssh://user@host:port`, as zen-server's
    /// `machines::ssh_target` writes it. Any other target is unchanged.
    public static func storedTarget(_ target: String) -> String {
        guard !target.hasPrefix("ssh://") else { return target }
        let host = target.lastIndex(of: "@").map { target[target.index(after: $0)...] } ?? target[...]
        guard let colon = host.firstIndex(of: ":") else { return target }
        let port = host[host.index(after: colon)...]
        let isPort = !port.isEmpty && port.allSatisfy { $0.isASCII && $0.isNumber }
        return colon != host.startIndex && isPort ? "ssh://\(target)" : target
    }

    /// How long the CLI's own work may take, not counting time a person spends answering. An install copies the
    /// server over the line.
    public static let timeout: TimeInterval = 600
}
