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

    public init(
        argv: [String], cwd: String? = nil, environment: [String: String] = [:], labels: [String: String] = [:],
        name: String? = nil, columns: Int? = nil, rows: Int? = nil
    ) {
        self.argv = argv
        self.cwd = cwd
        self.environment = environment
        self.labels = labels
        self.name = name
        self.columns = columns
        self.rows = rows
    }

    var params: [String: Any] {
        var params: [String: Any] = ["argv": argv, "env": environment, "labels": labels]
        params["cwd"] = cwd
        params["name"] = name
        if let columns, let rows { params["size"] = ["cols": columns, "rows": rows] }
        return params
    }
}
