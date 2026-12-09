import Dispatch

/// When a command must have finished by, read again while it runs, so the time can move.
public protocol CommandDeadline: Sendable {
    /// The moment the command runs out of time; `.distantFuture` while the clock is stopped.
    func ends() -> DispatchTime
}
