/// The answer to `terminal.outlive_parent` or `terminal.end_with_parent` was lost and the terminal's record does
/// not show the change, which may still be made.
public struct ParentCallUnconfirmed: Error, Equatable, Sendable {
    public init() {}
}
