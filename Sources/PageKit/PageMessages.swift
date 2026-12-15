import ControlProtocol
import Foundation
import os

/// Waiters on a page's `window.zen.send(value)` messages.
@MainActor
public final class PageMessages {
    /// How a wait for a message from the page ended.
    public enum Outcome: Equatable, Sendable {
        case message(JSONValue)
        case ended
        case timedOut
        case cancelled
    }

    private struct Waiter {
        let continuation: CheckedContinuation<Outcome, Never>
        let timer: Task<Void, Never>
    }

    private var waiterOrder: [UUID] = []
    private var waiters: [UUID: Waiter] = [:]
    private let cancelledIDs = OSAllocatedUnfairLock(initialState: Set<UUID>())
    private let sleep: @Sendable (Double) async -> Void
    private var hasEnded = false

    /// Whether a caller is currently waiting for a message from this page.
    public var hasWaiters: Bool { !waiters.isEmpty }

    public init(sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.sleep = sleep
    }

    /// Delivers `value` to the oldest held wait, returning whether a wait took it.
    public func deliver(_ value: JSONValue) -> Bool {
        guard !hasEnded else { return false }
        while let id = waiterOrder.first {
            if cancelledIDs.withLock({ $0.remove(id) != nil }) {
                finish(id, with: .cancelled)
                continue
            }
            if waiters[id] != nil {
                finish(id, with: .message(value))
                return true
            }
            waiterOrder.removeFirst()
        }
        return false
    }

    /// Answers every held wait with `ended`, leaving later waits open for a new owner.
    public func endPending() {
        let ids = waiterOrder
        waiterOrder.removeAll()
        for id in ids { finish(id, with: .ended) }
    }

    /// Answers every wait with `ended`, and every later one at once.
    public func end() {
        hasEnded = true
        endPending()
    }

    /// Waits up to `seconds` for a message from the page.
    public func wait(within seconds: Double) async -> Outcome {
        if Task.isCancelled { return .cancelled }
        if hasEnded { return .ended }
        let id = UUID()
        let cancelledIDs = self.cancelledIDs
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    _ = cancelledIDs.withLock { $0.remove(id) }
                    return continuation.resume(returning: .cancelled)
                }
                let sleep = self.sleep
                let timer = Task { @MainActor in
                    await sleep(seconds)
                    if !Task.isCancelled { self.finish(id, with: .timedOut) }
                }
                waiterOrder.append(id)
                waiters[id] = Waiter(continuation: continuation, timer: timer)
            }
        } onCancel: {
            _ = cancelledIDs.withLock { $0.insert(id) }
            Task { @MainActor in self.finish(id, with: .cancelled) }
        }
    }

    private func finish(_ id: UUID, with outcome: Outcome) {
        _ = cancelledIDs.withLock { $0.remove(id) }
        if let index = waiterOrder.firstIndex(of: id) { waiterOrder.remove(at: index) }
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.continuation.resume(returning: outcome)
    }
}
