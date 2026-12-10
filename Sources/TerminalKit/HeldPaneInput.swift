import Foundation
import os

/// Input that a pane on another machine holds while something reaches that machine first.
public final class HeldPaneInput: Sendable {
    /// The machine the pane runs on, by the local server's name for it.
    public let machine: String
    private let send: @Sendable () -> Void
    private let isReleased = OSAllocatedUnfairLock(initialState: false)

    /// A hold already in place, which `send` ends.
    public init(machine: String, send: @escaping @Sendable () -> Void) {
        self.machine = machine
        self.send = send
    }

    /// Sends the held input in the order it was made, unless another hold still runs. Later calls do nothing.
    public func release() {
        let isFirst = isReleased.withLock { released in
            defer { released = true }
            return !released
        }
        if isFirst { send() }
    }
}
