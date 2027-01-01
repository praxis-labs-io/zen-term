import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ChipSheenTests {
    @Test func aChipsFootChangesOnlyTheShade() {
        #expect(ChipSheen.colors(.chip).map(\.alpha) == [0.15, 0, 0, 0.15])
        #expect(ChipSheen.colors(.chip, chipFoot: 0.05).map(\.alpha) == [0.15, 0, 0, 0.05])
    }
}
