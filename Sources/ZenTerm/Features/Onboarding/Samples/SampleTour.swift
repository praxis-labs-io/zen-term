import Foundation

// Moves an example on its own, one step per interval, until something holds it or it has no next step.
final class SampleTour {
    enum Hold { case pointer, focus, hidden, reducedMotion }

    private let clock: MainClock
    private let interval: () -> TimeInterval?
    private let advance: () -> Void
    private var holds: Set<Hold> = []
    private var isRunning = false
    private var cancelNext: MainClock.Cancel?

    init(
        clock: MainClock, every interval: @escaping () -> TimeInterval? = { Motion.Sample.interval },
        advance: @escaping () -> Void
    ) {
        self.clock = clock
        self.interval = interval
        self.advance = advance
    }

    func start(after delay: TimeInterval?) {
        isRunning = true
        refreshMotion()
        schedule(after: delay)
    }

    func hold(_ reason: Hold, _ held: Bool) {
        let wasHeld = !holds.isEmpty
        if held { holds.insert(reason) } else { holds.remove(reason) }
        if wasHeld != !holds.isEmpty { schedule(after: interval()) }
    }

    func refreshMotion() { hold(.reducedMotion, Motion.isReduceMotionEnabled()) }

    // The person's own move gets a full interval before the next one.
    func restart() { schedule(after: interval()) }

    func cancel() {
        isRunning = false
        cancelNext?()
        cancelNext = nil
    }

    private func schedule(after delay: TimeInterval?) {
        cancelNext?()
        cancelNext = nil
        guard isRunning, holds.isEmpty, let delay else { return }
        cancelNext = clock.schedule(after: delay) { [weak self] in
            guard let self else { return }
            advance()
            schedule(after: interval())
        }
    }
}
