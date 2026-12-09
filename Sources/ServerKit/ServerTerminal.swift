import Foundation

/// A terminal zen-server runs, as `terminal.get` reports it.
public struct ServerTerminal: Decodable, Equatable, Sendable {
    /// `t7`: the terminal's address on this server, for as long as the server keeps its record.
    public let address: String
    public let name: String?
    /// `live` or `finished`.
    public let state: String
    public let pid: Int?
    public let argv: [String]
    public let cwd: String
    public let labels: [String: String]
    /// The terminal that started it, as `t7` or `machine/t7`. Nil: it has no parent.
    public let parent: String?
    public let columns: Int
    public let rows: Int
    public let title: String?
    public let reason: String?
    public let exitCode: Int32?
    public let signal: Int32?

    public var isLive: Bool { state == "live" }

    /// Whether the program exited or was killed. False while it runs, and for one the server lost and never kept.
    public var endedForGood: Bool { !isLive && (reason == "exited" || reason == "killed") }

    /// How the program ended, with `reason` when the record names none. Nil while it runs.
    public func ending(or reason: String) -> TerminalEnding? {
        isLive ? nil : TerminalEnding(reason: self.reason ?? reason, exitCode: exitCode, signal: signal)
    }

    private enum CodingKeys: String, CodingKey {
        case address, name, state, pid, argv, cwd, labels, parent, rows, title, reason, signal
        case columns = "cols"
        case exitCode = "exit_code"
    }
}
