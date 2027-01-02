import Foundation

final class MachineLoginProgress {
    private let clock: MainClock
    private var visibleUntil: Date?
    private var cancelResult: MainClock.Cancel?

    init(clock: MainClock = TimerClock()) {
        self.clock = clock
    }

    isolated deinit { cancelResult?() }

    func receive(_ state: MachineSetup.State, show: @escaping (MachineSetup.State) -> Void) {
        cancelResult?()
        cancelResult = nil
        switch state {
        case .running(.logIn):
            if visibleUntil == nil { visibleUntil = clock.now.addingTimeInterval(Motion.Linger.ack) }
        case .failed, .done:
            let remaining = visibleUntil?.timeIntervalSince(clock.now) ?? 0
            visibleUntil = nil
            if remaining > 0 {
                cancelResult = clock.schedule(after: remaining) { show(state) }
                return
            }
        default:
            visibleUntil = nil
        }
        show(state)
    }
}
