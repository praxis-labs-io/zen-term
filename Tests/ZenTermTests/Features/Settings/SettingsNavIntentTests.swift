import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct SettingsNavIntentTests {
    @Test func crossingShortcutsNeverMountsIt() {
        let clock = ManualClock()
        let intent = SettingsNavIntent(clock: clock)
        var mounted: [SettingsLanding] = []
        intent.released(on: .shortcuts) { mounted.append(.shortcuts) }
        intent.moved()
        intent.released(on: .machines) { mounted.append(.machines) }
        #expect(mounted == [.machines])
        clock.advance(by: 1)
        #expect(mounted == [.machines])
    }

    @Test func settlingOnShortcutsMountsOnce() {
        let clock = ManualClock()
        let intent = SettingsNavIntent(clock: clock)
        var mounts = 0
        intent.released(on: .shortcuts) { mounts += 1 }
        #expect(mounts == 0)
        clock.advance(by: 1)
        #expect(mounts == 1)
    }
}
