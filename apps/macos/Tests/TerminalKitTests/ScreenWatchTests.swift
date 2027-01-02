import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked)
struct ScreenWatchTests {
    private let power = NotificationCenter()

    @Test func theScreenIsInViewOnlyWhileAwakeAndUnlocked() {
        let screen = watch()
        var told = 0
        let observer = NotificationCenter.default.addObserver(
            forName: ScreenWatch.didChange, object: screen, queue: nil
        ) { _ in MainActor.assumeIsolated { told += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        #expect(screen.isInView)
        power.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(!screen.isInView, "asleep")
        screen.lockChanged(Notification(name: ScreenWatch.locked))
        power.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(!screen.isInView, "awake, still locked")
        screen.lockChanged(Notification(name: ScreenWatch.unlocked))
        #expect(screen.isInView, "awake and unlocked")
        #expect(told == 4, "each change is announced once it holds")
    }

    @Test(arguments: [(true, false), (false, true)])
    func aWatchThatStartsOnADarkOrLockedScreenKnowsIt(isAsleep: Bool, isLocked: Bool) {
        let screen = watch(isAsleep: isAsleep, isLocked: isLocked)
        #expect(!screen.isInView)
        power.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        screen.lockChanged(Notification(name: ScreenWatch.unlocked))
        #expect(screen.isInView)
    }

    private func watch(isAsleep: Bool = false, isLocked: Bool = false) -> ScreenWatch {
        ScreenWatch(isAsleep: isAsleep, isLocked: isLocked, power: power)
    }
}
