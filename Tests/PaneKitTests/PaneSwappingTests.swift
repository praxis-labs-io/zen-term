import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PaneSwappingTests {
    private typealias Fixture = PaneLayoutFixture
    private let a = Fixture.a
    private let d = Fixture.d

    @Test func twoPanesTradePlaces_andEveryOtherFrameStays() throws {
        let tree = Fixture.example()
        let before = Fixture.frames(tree)

        let swapped = try #require(tree.swapping(a, with: d))

        let after = Fixture.frames(swapped)
        #expect(after[a] == before[d])
        #expect(after[d] == before[a])
        #expect(after[Fixture.b] == before[Fixture.b])
        #expect(after[Fixture.c] == before[Fixture.c])
        #expect(swapped.focusedLeaf == tree.focusedLeaf)
        #expect(Fixture.frames(try #require(swapped.swapping(a, with: d))) == before, "swapping back restores it")
    }

    @Test func placingAtASwapSlotIsTheSwap() {
        let tree = Fixture.example()
        let placed = tree.placing(a, at: .swap(with: d), newSplit: { SplitID(99) })
        #expect(placed.map(Fixture.frames) == tree.swapping(a, with: d).map(Fixture.frames))
        #expect(placed != nil)
    }

    @Test func aPaneDoesNotSwapWithItselfOrWithAPaneOutsideTheTree() {
        let tree = Fixture.example()
        #expect(tree.swapping(a, with: a) == nil)
        #expect(tree.swapping(a, with: Fixture.new) == nil)
        #expect(tree.swapping(Fixture.new, with: a) == nil)
    }
}
