import Foundation

/// A program for zen-server to start in a new terminal.
public struct TerminalRunRequest: Sendable, Equatable {
    /// The program and its arguments. Empty runs the server machine's own shell.
    public var argv: [String]
    public var cwd: String?
    /// Variables that override the server's own environment for this program.
    public var environment: [String: String]
    public var labels: [String: String]
    /// Unique among live terminals: 1 to 32 of `a-z 0-9 - _ .`.
    public var name: String?
    /// The grid the program starts with, before any viewer attaches.
    public var columns: Int?
    public var rows: Int?
    /// Whether the server recovers the terminal in place when it loses the program to anything but its own exit or
    /// a kill: with the resume command the program reported over OSC 7577, else a shell in its last folder.
    public var keep: Bool
    /// With `keep`, the shell argv the server brings the terminal back in when its program reported no resume
    /// command. Nil: the server's configured shell.
    public var restartShell: [String]?
    /// The added machine whose server runs it, by this server's name for it. Nil: this server.
    public var on: String?

    public init(
        argv: [String], cwd: String? = nil, environment: [String: String] = [:], labels: [String: String] = [:],
        name: String? = nil, columns: Int? = nil, rows: Int? = nil, keep: Bool = false, restartShell: [String]? = nil
    ) {
        self.argv = argv
        self.cwd = cwd
        self.environment = environment
        self.labels = labels
        self.name = name
        self.columns = columns
        self.rows = rows
        self.keep = keep
        self.restartShell = restartShell
    }

    var params: [String: Any] {
        var params: [String: Any] = ["argv": argv, "env": environment, "labels": labels, "keep": keep]
        params["cwd"] = cwd
        params["name"] = name
        params["restart_shell"] = restartShell
        params["on"] = on
        if let columns, let rows { params["size"] = ["cols": columns, "rows": rows] }
        return params
    }
}
