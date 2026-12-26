import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ToggleSwitchTests {
    @Test func aHeldKey_flipsOnce_andASecondPressFlipsBack() throws {
        for key in [TypedKey.returnKey, .space] {
            var changes: [Bool] = []
            let toggle = ToggleSwitch { changes.append($0) }

            toggle.keyDown(with: try key.event())
            for _ in 0..<3 { toggle.keyDown(with: try key.event(isARepeat: true)) }
            #expect(changes == [true])
            #expect(toggle.isOn)

            toggle.keyDown(with: try key.event())
            #expect(changes == [true, false])
            #expect(!toggle.isOn)
        }
    }
}
