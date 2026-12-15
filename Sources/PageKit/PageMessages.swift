import ControlProtocol
import Foundation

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
    private var hasEnded = false

    public init() {}

    /// Delivers `value` to the oldest held wait, returning whether a wait took it.
    public func deliver(_ value: JSONValue) -> Bool {
        guard !hasEnded else { return false }
        while !waiterOrder.isEmpty {
            let id = waiterOrder.removeFirst()
            if waiters[id] != nil {
                finish(id, with: .message(value))
                return true
            }
        }
        return false
    }

    /// Answers every wait with `ended`, and every later one at once.
    public func end() {
        hasEnded = true
        let ids = waiterOrder
        waiterOrder.removeAll()
        for id in ids { finish(id, with: .ended) }
    }

    /// Waits up to `seconds` for a message from the page.
    public func wait(within seconds: Double) async -> Outcome {
        if Task.isCancelled { return .cancelled }
        if hasEnded { return .ended }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: .cancelled) }
                let timer = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { self.finish(id, with: .timedOut) }
                }
                waiterOrder.append(id)
                waiters[id] = Waiter(continuation: continuation, timer: timer)
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, with: .cancelled) }
        }
    }

    private func finish(_ id: UUID, with outcome: Outcome) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.continuation.resume(returning: outcome)
    }
}
