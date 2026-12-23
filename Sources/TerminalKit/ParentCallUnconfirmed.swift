/// The answer to `terminal.outlive_parent` or `terminal.end_with_parent` was lost and the terminal could not be read
/// after, so the change may have been made.
public struct ParentCallUnconfirmed: Error, Equatable, Sendable {
    public init() {}
}
