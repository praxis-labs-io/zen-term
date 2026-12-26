import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct DrawerSizingTests {
    private let sizing = DrawerSizing(axis: 1000, maxFraction: 0.7)

    @Test func theDrawerStartsHalfAGapBeyondTheDividerCenter() {
        #expect(sizing.draggedRatio(center: 588, gap: 24, current: 300, room: 500) == 0.4)
    }

    @Test func draggingOutsideTheTabStopsAtTheDrawerLimits() {
        #expect(sizing.draggedRatio(center: 1100, gap: 8, current: 300, room: 500) == 0.16)
        #expect(sizing.draggedRatio(center: -100, gap: 8, current: 300, room: 500) == 0.7)
    }

    @Test func draggingFromOutsideTheLimitsNeverJumpsToTheLimit() {
        let short = DrawerSizing(axis: 400, maxFraction: 0.7)
        #expect(short.draggedRatio(center: 294, gap: 8, current: 112, room: 40) == 112.0 / 400)
        #expect(short.draggedRatio(center: 274, gap: 8, current: 112, room: 40) == 122.0 / 400)
        #expect(sizing.draggedRatio(center: 186, gap: 8, current: 800, room: 100) == 0.8)
        #expect(sizing.draggedRatio(center: 206, gap: 8, current: 800, room: 100) == 0.79)
    }

    @Test func growingStopsAtThePaneFloorsButShrinkingStillWorks() {
        #expect(sizing.draggedRatio(center: 100, gap: 8, current: 300, room: 50) == 0.35)
        #expect(sizing.draggedRatio(center: 100, gap: 8, current: 300, room: -20) == 0.3)
        #expect(sizing.draggedRatio(center: 796, gap: 8, current: 300, room: -20) == 0.2)
    }
}
