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
    /// How a person ended the program, nil while it runs, when no person ended it, or for a value this build
    /// does not know.
    public let endedByUser: ServerUserEnd?
    /// The program's own OSC 7501 report, nil when it never sent one or once it ended.
    public let status: ServerProgramStatus.Report?
    /// How many times the report has left `working`.
    public let turn: UInt64
    /// What runs in front now, nil when the server has not read it or the program ended.
    public let foreground: TerminalForeground?

    /// How many times it stopped, blocked or ended.
    public let news: UInt64
    /// How many of those its parent saw by acting on it, and how many a note told its parent.
    public let seen: UInt64
    public let noted: UInt64

    /// Whether it ended and its parent knows.
    public var endIsHeard: Bool { !isLive && news <= max(seen, noted) }

    public var isLive: Bool { state == "live" }

    /// Whether the program exited or was killed. False while it runs, and for one the server lost and never kept.
    public var endedForGood: Bool { !isLive && (reason == "exited" || reason == "killed") }

    /// How the program ended, with `reason` when the record names none. Nil while it runs.
    public func ending(or reason: String) -> TerminalEnding? {
        isLive ? nil : TerminalEnding(reason: self.reason ?? reason, exitCode: exitCode, signal: signal)
    }

    /// Whether something other than its own shell runs in front, as a close that would stop it reads it.
    public var isBusy: Bool { isLive && foreground.map { !$0.shell } == true }

    private enum CodingKeys: String, CodingKey {
        case address, name, state, pid, argv, cwd, labels, parent, rows, title, reason, signal, status, turn, foreground
        case news, seen, noted
        case columns = "cols"
        case exitCode = "exit_code"
        case endedByUser = "ended_by_user"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decode(String.self, forKey: .address)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        state = try c.decode(String.self, forKey: .state)
        pid = try c.decodeIfPresent(Int.self, forKey: .pid)
        argv = try c.decode([String].self, forKey: .argv)
        cwd = try c.decode(String.self, forKey: .cwd)
        labels = try c.decode([String: String].self, forKey: .labels)
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        columns = try c.decode(Int.self, forKey: .columns)
        rows = try c.decode(Int.self, forKey: .rows)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        exitCode = try c.decodeIfPresent(Int32.self, forKey: .exitCode)
        signal = try c.decodeIfPresent(Int32.self, forKey: .signal)
        endedByUser = try c.decodeIfPresent(String.self, forKey: .endedByUser).flatMap(ServerUserEnd.init(rawValue:))
        status = try c.decodeIfPresent(ServerProgramStatus.Report.self, forKey: .status)
        turn = try c.decodeIfPresent(UInt64.self, forKey: .turn) ?? 0
        news = try c.decodeIfPresent(UInt64.self, forKey: .news) ?? 0
        seen = try c.decodeIfPresent(UInt64.self, forKey: .seen) ?? 0
        noted = try c.decodeIfPresent(UInt64.self, forKey: .noted) ?? 0
        foreground = try c.decodeIfPresent(TerminalForeground.self, forKey: .foreground)
    }
}
