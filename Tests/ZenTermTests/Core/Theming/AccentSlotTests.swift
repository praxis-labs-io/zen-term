import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AccentSlotTests {
    @Test(arguments: [
        ("black", 0, "Black"), ("red", 1, "Red"), ("green", 2, "Green"), ("yellow", 3, "Yellow"), ("blue", 4, "Blue"),
        ("magenta", 5, "Magenta"), ("cyan", 6, "Cyan"), ("white", 7, "White"), ("bright-black", 8, "Bright Black"),
        ("bright-red", 9, "Bright Red"), ("bright-green", 10, "Bright Green"), ("bright-yellow", 11, "Bright Yellow"),
        ("bright-blue", 12, "Bright Blue"), ("bright-magenta", 13, "Bright Magenta"),
        ("bright-cyan", 14, "Bright Cyan"), ("bright-white", 15, "Bright White"),
    ])
    func aNamedSlotIsItsAnsiColor(_ token: String, _ index: Int, _ name: String) throws {
        let slot = try #require(accentSlot(value: token))
        #expect(slot.ansiIndex == index)
        #expect(slot.displayName == name)
    }
}
