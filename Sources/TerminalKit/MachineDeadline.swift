import Foundation
import ServerKit
import os

/// The time limit of one run of the machine CLI. It stops counting while the run waits on a person's answer, so only
/// the CLI's own work spends it.
public final class MachineDeadline: CommandDeadline {
    private struct Clock {
        var limit: UInt64
        var start: UInt64
        var pausedAt: UInt64?
        var paused: UInt64 = 0
        var cancelled = false
    }

    let seconds: TimeInterval
    private let now: @Sendable () -> UInt64
    private let clock: OSAllocatedUnfairLock<Clock>

    public convenience init(unattended seconds: TimeInterval) {
        self.init(unattended: seconds) { DispatchTime.now().uptimeNanoseconds }
    }

    init(unattended seconds: TimeInterval, now: @escaping @Sendable () -> UInt64) {
        self.seconds = seconds
        self.now = now
        clock = OSAllocatedUnfairLock(initialState: Clock(limit: UInt64(seconds * 1_000_000_000), start: now()))
    }

    /// Stops the clock while a person is asked something. Pausing a paused deadline changes nothing.
    public func pause() {
        let at = now()
        clock.withLock { if $0.pausedAt == nil { $0.pausedAt = at } }
    }

    /// Starts the clock again once the answer is in.
    public func resume() {
        let at = now()
        clock.withLock { clock in
            guard let pausedAt = clock.pausedAt else { return }
            clock.paused += at - pausedAt
            clock.pausedAt = nil
        }
    }

    /// Calls the run off: its time is up now, and the CLI ends with the ssh it started.
    public func cancel() {
        clock.withLock { $0.cancelled = true }
    }

    public var isCancelled: Bool { clock.withLock(\.cancelled) }

    public func ends() -> DispatchTime {
        clock.withLock { clock in
            guard !clock.cancelled else { return DispatchTime(uptimeNanoseconds: 0) }
            guard clock.pausedAt == nil else { return .distantFuture }
            return DispatchTime(uptimeNanoseconds: clock.start + clock.paused + clock.limit)
        }
    }
}
