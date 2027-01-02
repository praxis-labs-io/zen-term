import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct IconButtonTests {
    @Test func aHeldKey_pressesOnce() throws {
        var presses = 0
        let button = IconButton(symbol: "xmark", accessibilityLabel: "Close") { presses += 1 }
        button.isKeyboardFocusable = true

        for key in [TypedKey.returnKey, .space] {
            presses = 0
            button.keyDown(with: try key.event())
            button.keyDown(with: try key.event(isARepeat: true))
            #expect(presses == 1)
        }
    }
}
