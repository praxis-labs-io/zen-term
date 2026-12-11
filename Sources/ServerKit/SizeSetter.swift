/// Whose viewer sets a server terminal's size, as the server names it to one viewer.
public enum SizeSetter: Equatable, Sendable {
    case thisViewer
    /// A viewer on the machine with this server core id.
    case machine(String)
    /// No viewer: the terminal keeps the last size set, or runs at the server's own.
    case nobody
}
