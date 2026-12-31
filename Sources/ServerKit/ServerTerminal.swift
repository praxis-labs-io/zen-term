import ControlProtocol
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
    /// Whether it ends when its parent's program ends. Nil from a server that does not say.
    public let endsWithParent: Bool?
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

    /// How its first task went, from the run that started it, and later only for one that was not sent in time.
    public let firstTask: FirstTask?
    /// Where and when a person last typed, pasted or clicked into it from a viewer. Nil when nobody has, or from a
    /// server too old to say.
    public let lastTyped: LastTyped?

    /// The machine a person last typed into a terminal from, and when.
    public struct LastTyped: Decodable, Equatable, Sendable {
        /// The core id of the viewer's machine. Nil through a relay too old to name it.
        public let machine: String?
        /// Milliseconds since the epoch.
        public let ms: Int64

        public init(machine: String?, ms: Int64) {
            self.machine = machine
            self.ms = ms
        }
    }

    /// Whether a first task went in, and why not when it did not.
    public struct FirstTask: Decodable, Equatable, Sendable {
        public let sent: Bool
        /// `blocked`, `not_ready` or `no_status` when it was not sent in time.
        public let kind: String?
        /// The server's words for why it was not sent, or gave it up.
        public let reason: String?
        /// True while the server keeps it to send once the program is ready.
        public let kept: Bool?
        /// The last lines on the screen, only in the answer of the run that did not send it.
        public let text: String?

        public init(
            sent: Bool, kind: String? = nil, reason: String? = nil, kept: Bool? = nil, text: String? = nil
        ) {
            self.sent = sent
            self.kind = kind
            self.reason = reason
            self.kept = kept
            self.text = text
        }
    }

    public var isLive: Bool { state == "live" }

    /// Whether its program ended for any reason. One the server lost and is to restart in place stays live.
    public var isFinished: Bool { state == "finished" }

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
        case columns = "cols"
        case exitCode = "exit_code"
        case endedByUser = "ended_by_user"
        case firstTask = "first_message"
        case endsWithParent = "die_with_parent"
        case lastTyped = "last_typed"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decode(String.self, forKey: .address)
        name = try c.decodeIfPresent(String.self, forKey: .name).map(DisplayName.singleLine)
        state = try c.decode(String.self, forKey: .state)
        pid = try c.decodeIfPresent(Int.self, forKey: .pid)
        argv = try c.decode([String].self, forKey: .argv)
        cwd = try c.decode(String.self, forKey: .cwd)
        var labels = try c.decode([String: String].self, forKey: .labels)
        for key in ServerLabel.names { labels[key] = DisplayName.shown(labels[key]) }
        self.labels = labels
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        endsWithParent = try c.decodeIfPresent(Bool.self, forKey: .endsWithParent)
        columns = try c.decode(Int.self, forKey: .columns)
        rows = try c.decode(Int.self, forKey: .rows)
        title = try c.decodeIfPresent(String.self, forKey: .title).map(DisplayName.singleLine)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        exitCode = try c.decodeIfPresent(Int32.self, forKey: .exitCode)
        signal = try c.decodeIfPresent(Int32.self, forKey: .signal)
        endedByUser = try c.decodeIfPresent(String.self, forKey: .endedByUser).flatMap(ServerUserEnd.init(rawValue:))
        status = try c.decodeIfPresent(ServerProgramStatus.Report.self, forKey: .status)
        turn = try c.decodeIfPresent(UInt64.self, forKey: .turn) ?? 0
        foreground = try c.decodeIfPresent(TerminalForeground.self, forKey: .foreground)
        firstTask = try c.decodeIfPresent(FirstTask.self, forKey: .firstTask)
        lastTyped = try c.decodeIfPresent(LastTyped.self, forKey: .lastTyped)
    }
}
