import Foundation

// The time a main-thread delay reads and schedules on, so a test can drive it instead of waiting.
protocol MainClock: AnyObject {
    typealias Cancel = () -> Void

    var now: Date { get }
    func schedule(after seconds: TimeInterval, _ fire: @escaping () -> Void) -> Cancel
}

extension MainClock {
    // The next tick is scheduled after this one runs, so a tick that cancels stops the next.
    func repeating(every interval: TimeInterval, _ tick: @escaping () -> Void) -> Cancel {
        let ticker = Ticker()
        ticker.arm(on: self, every: interval, tick)
        return ticker.stop
    }
}

private final class Ticker {
    private var cancelNext: MainClock.Cancel?
    private var isStopped = false

    func arm(on clock: MainClock, every interval: TimeInterval, _ tick: @escaping () -> Void) {
        cancelNext = clock.schedule(after: interval) { [self] in
            guard !isStopped else { return }
            tick()
            if !isStopped { arm(on: clock, every: interval, tick) }
        }
    }

    func stop() {
        isStopped = true
        cancelNext?()
        cancelNext = nil
    }
}
