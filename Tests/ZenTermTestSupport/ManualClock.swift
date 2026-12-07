import Foundation

/// A clock that moves only when a test advances it, firing what falls due in time order.
public final class ManualClock {
    private struct Pending {
        let id: Int
        var due: Date
        let fire: () -> Void
    }

    public var now = Date(timeIntervalSinceReferenceDate: 0)
    private var pending: [Pending] = []
    private var nextID = 0

    public init() {}

    public var hasPendingWork: Bool { !pending.isEmpty }

    /// Returns the cancel for the scheduled `fire`.
    public func schedule(after seconds: TimeInterval, _ fire: @escaping () -> Void) -> () -> Void {
        nextID += 1
        let id = nextID
        pending.append(Pending(id: id, due: now.addingTimeInterval(seconds), fire: fire))
        return { [weak self] in self?.pending.removeAll { $0.id == id } }
    }

    /// Moves time forward and fires everything due by then, including what those firings schedule.
    public func advance(by seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while let next = pending.filter({ $0.due <= end }).min(by: { ($0.due, $0.id) < ($1.due, $1.id) }) {
            pending.removeAll { $0.id == next.id }
            now = max(now, next.due)
            next.fire()
        }
        now = end
    }

    /// Moves time forward with everything scheduled, as a Mac asleep does, so nothing falls due.
    public func sleep(for seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        for index in pending.indices { pending[index].due.addTimeInterval(seconds) }
    }
}
