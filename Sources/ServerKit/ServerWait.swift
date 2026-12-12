import Foundation

/// How a `terminal.wait`, or a send's wait, ended.
public struct ServerWait: Decodable, Equatable, Sendable {
    /// The terminal waited on, or for a children wait, the parent.
    public let terminal: String
    /// False on a timeout, while the terminal still runs.
    public let ended: Bool
    /// `status`, `exit`, `output`, `timeout`, `not_started`, `children` or `message`; for each child, `status`, `exit`
    /// or `running`.
    public let reason: String
    /// The program's status word when the wait ended.
    public let status: String?
    public let exitCode: Int32?
    public let signal: Int32?
    /// How a person ended the program, nil when no person did or for a value this build does not know.
    public let endedByUser: ServerUserEnd?
    /// For a children wait, one wait per child.
    public let children: [ServerWait]
    /// For a message, the sender's address, nil when a person typed it.
    public let from: String?

    public init(
        terminal: String, ended: Bool, reason: String, status: String? = nil, exitCode: Int32? = nil,
        signal: Int32? = nil, endedByUser: ServerUserEnd? = nil, children: [ServerWait] = [], from: String? = nil
    ) {
        self.terminal = terminal
        self.ended = ended
        self.reason = reason
        self.status = status
        self.exitCode = exitCode
        self.signal = signal
        self.endedByUser = endedByUser
        self.children = children
        self.from = from
    }

    private enum CodingKeys: String, CodingKey {
        case terminal, ended, reason, status, signal, children, from
        case exitCode = "exit_code"
        case endedByUser = "ended_by_user"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            terminal: try c.decode(String.self, forKey: .terminal), ended: try c.decode(Bool.self, forKey: .ended),
            reason: try c.decode(String.self, forKey: .reason),
            status: try c.decodeIfPresent(String.self, forKey: .status),
            exitCode: try c.decodeIfPresent(Int32.self, forKey: .exitCode),
            signal: try c.decodeIfPresent(Int32.self, forKey: .signal),
            endedByUser: try c.decodeIfPresent(String.self, forKey: .endedByUser).flatMap(
                ServerUserEnd.init(rawValue:)),
            children: try c.decodeIfPresent([ServerWait].self, forKey: .children) ?? [],
            from: try c.decodeIfPresent(String.self, forKey: .from))
    }
}
