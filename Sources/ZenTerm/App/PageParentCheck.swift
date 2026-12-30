// Closes the open pages whose parent ended while this app was not told: before it launched, or on a machine out of reach.
final class PageParentCheck {
    private let parents: @MainActor () -> Set<String>
    private let ended: @MainActor (Set<String>) async -> Set<String>
    private let close: @MainActor (Set<String>) -> Void
    private var asking: Task<Void, Never>?
    private var asksAgain = false

    init(
        parents: @escaping @MainActor () -> Set<String>, ended: @escaping @MainActor (Set<String>) async -> Set<String>,
        close: @escaping @MainActor (Set<String>) -> Void
    ) {
        self.parents = parents
        self.ended = ended
        self.close = close
    }

    // A check asked for during another runs once that one answers, since a machine may have connected meanwhile.
    @discardableResult
    func run() -> Task<Void, Never> {
        if let asking {
            asksAgain = true
            return asking
        }
        let task = Task {
            repeat {
                asksAgain = false
                let parents = parents()
                let ended = parents.isEmpty ? [] : await ended(parents)
                if !ended.isEmpty { close(ended) }
            } while asksAgain
            asking = nil
        }
        asking = task
        return task
    }
}
