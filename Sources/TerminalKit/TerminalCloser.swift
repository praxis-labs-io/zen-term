/// Who closed a terminal's pane. A person's close reaches the terminal's server, so its parent's note says the user
/// ended it.
public enum TerminalCloser: Sendable {
    case user
    case agent
}
