import Foundation

final class SettingsNavIntent {
    private let clock: MainClock
    private var cancel: MainClock.Cancel?

    init(clock: MainClock = TimerClock()) { self.clock = clock }

    func moved() {
        cancel?()
        cancel = nil
    }

    func released(on landing: SettingsLanding, mount: @escaping () -> Void) {
        moved()
        guard landing == .shortcuts else { return mount() }
        cancel = clock.schedule(after: Motion.settingsNavSettle, mount)
    }
}
