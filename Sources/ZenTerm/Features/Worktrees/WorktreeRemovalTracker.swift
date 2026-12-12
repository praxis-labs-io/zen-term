import Foundation
import TerminalKit
import WorktreeKit

// App-wide, so no window opens a tab into a worktree still being deleted. Main-thread only.
final class WorktreeRemovalTracker {
    // Past this, `git` has stopped answering and must not hold the process open.
    static let quitBudget: TimeInterval = 15

    private(set) var inFlight: Set<URL> = []

    enum Change {
        case began(URL)
        case removed(URL, by: TerminalCloser)
        case failed(URL)
    }

    var onChanged: ((Change) -> Void)?

    private final class Waiter {
        var completion: (() -> Void)?
        init(_ completion: @escaping () -> Void) { self.completion = completion }
    }
    private var waiters: [Waiter] = []
    private let clock: MainClock

    init(clock: MainClock = TimerClock()) {
        self.clock = clock
    }

    func remove(_ worktree: Worktree, in parent: URL, completion: @escaping (Error?) -> Void) {
        guard !isRemoving(worktree.path) else {
            return completion(WorktreeStore.WorktreeError.alreadyRemoving(worktree.name))
        }
        begin(worktree.path)
        onChanged?(.began(worktree.path))
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try WorktreeStore.remove(worktree, in: parent, on: .thisMac) }
            DispatchQueue.main.async {
                self.finish(worktree.path)
                switch result {
                case .success:
                    self.onChanged?(.removed(worktree.path, by: .user))
                    completion(nil)
                case .failure(let error):
                    self.onChanged?(.failed(worktree.path))
                    completion(error)
                }
            }
        }
    }

    // `zen worktree remove` deletes the folder in its own process, so every window hears of it as of its own removal.
    func removedElsewhere(_ path: URL) {
        onChanged?(.removed(path, by: .agent))
    }

    // Quit waits on this: exiting mid-delete leaves a half-removed folder and git's entry for it.
    func whenIdle(within budget: TimeInterval = quitBudget, then completion: @escaping () -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !inFlight.isEmpty else { return completion() }
        let waiter = Waiter(completion)
        waiters.append(waiter)
        _ = clock.schedule(after: budget) { [weak self] in self?.fire(waiter) }
    }

    func begin(_ path: URL) {
        dispatchPrecondition(condition: .onQueue(.main))
        inFlight.insert(path.standardizedFileURL)
    }

    func finish(_ path: URL) {
        dispatchPrecondition(condition: .onQueue(.main))
        inFlight.remove(path.standardizedFileURL)
        guard inFlight.isEmpty else { return }
        for waiter in waiters { fire(waiter) }
    }

    func isRemoving(_ path: URL) -> Bool { inFlight.contains(path.standardizedFileURL) }

    private func fire(_ waiter: Waiter) {
        guard let completion = waiter.completion else { return }
        waiter.completion = nil
        waiters.removeAll { $0 === waiter }
        completion()
    }
}
