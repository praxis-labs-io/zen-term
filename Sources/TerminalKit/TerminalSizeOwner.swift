/// Who sets the size of a terminal this pane draws at a size other than its own.
public enum TerminalSizeOwner: Equatable, Sendable {
    /// Another machine, by the name this Mac's server gives it.
    case machine(String)
    /// A machine this Mac's server has not added.
    case anotherMachine
    /// Another client on this Mac, such as an `hc attach`.
    case anotherWindow
}
