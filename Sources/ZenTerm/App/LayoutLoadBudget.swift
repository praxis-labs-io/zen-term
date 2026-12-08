import Foundation

// How long a restore waits on its layout load before the launch opens a fresh window.
final class LayoutLoadBudget {
    var clock: MainClock = TimerClock()
    private(set) var isAwaiting = false
    private var cancelExpiry: MainClock.Cancel?

    // A restore started while an earlier one awaits takes over, so the earlier timer never fires into it.
    func start(_ seconds: TimeInterval, onExpiry: @escaping () -> Void) {
        cancelExpiry?()
        isAwaiting = true
        cancelExpiry = clock.schedule(after: seconds) { [weak self] in
            guard let self else { return }
            cancelExpiry = nil
            isAwaiting = false
            onExpiry()
        }
    }

    func answer() -> Bool {
        let inTime = isAwaiting
        isAwaiting = false
        cancelExpiry?()
        cancelExpiry = nil
        return inTime
    }
}
