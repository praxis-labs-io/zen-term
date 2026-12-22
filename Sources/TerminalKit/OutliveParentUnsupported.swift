import ServerKit

/// The terminal's server is older than `terminal.outlive_parent`, so the terminal still ends with its parent.
/// `machine` names an added machine's server, nil for this Mac's.
public struct OutliveParentUnsupported: Error, Equatable, Sendable {
    public let machine: String?

    public init(machine: String?) { self.machine = machine }

    /// The refusal `error` stands for when the server at `address` does not know the call, else nil.
    public init?(_ error: Error, at address: String) {
        guard case ServerError.refused(let kind, _, _) = error, kind == "unknown_method" || kind == "needs_update"
        else { return nil }
        machine = TerminalAddress.machine(of: address)
    }
}
