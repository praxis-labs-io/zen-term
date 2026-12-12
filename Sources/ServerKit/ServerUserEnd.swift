import Foundation

/// How a person ended a terminal's program, as the server records it on the finished terminal.
public enum ServerUserEnd: String, Equatable, Sendable {
    /// A person quit the app the program launched, and the program exited within the server's window.
    case quit
    /// A person closed the program's pane: a `terminal.kill` with `by_user` ended it.
    case close
    /// The program exited right after a person's input in its pane.
    case keys
}
