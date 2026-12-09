import Dispatch

/// When a command must have finished by, read again while it runs, so the time can move.
public protocol CommandDeadline: Sendable {
    /// The moment the command runs out of time; `.distantFuture` while the clock is stopped.
    func ends() -> DispatchTime
    /// True once the command was called off, so running out of time is a cancel, not a timeout.
    var isCancelled: Bool { get }
}
