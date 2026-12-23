import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A window 800 by 600, measured from its top left, and a pill 120 by 24.
@Suite(.leakChecked)
@MainActor
struct DragPillTests {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let size = CGSize(width: 120, height: 24)

    private func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        DragPill.frame(of: size, at: CGPoint(x: x, y: y), in: bounds)
    }

    @Test func thePillSitsBelowAndRightOfThePointer_clearOfIt() {
        let pill = frame(400, 300)
        #expect(pill.size == size)
        #expect(pill.minX > 400 && pill.minY > 300)
    }

    @Test func thePillKeepsItsOffsetAsThePointerMoves() {
        let (first, second) = (frame(100, 100), frame(350, 420))
        #expect(second.minX - first.minX == 250)
        #expect(second.minY - first.minY == 320)
    }

    @Test func atTheTrailingEdgeThePillCrossesToThePointersLeft() {
        let pill = frame(790, 300)
        #expect(pill.maxX < 790)
        #expect(bounds.contains(pill))
    }

    @Test func atTheBottomEdgeThePillCrossesAboveThePointer() {
        let pill = frame(400, 595)
        #expect(pill.maxY < 595)
        #expect(bounds.contains(pill))
    }

    @Test(arguments: [(0.0, 0.0), (800.0, 0.0), (0.0, 600.0), (800.0, 600.0), (-40.0, -40.0)])
    func thePillStaysWholeInsideTheWindow_andNeverUnderThePointer(_ x: Double, _ y: Double) {
        let pill = frame(x, y)
        #expect(bounds.contains(pill))
        #expect(!pill.contains(CGPoint(x: x, y: y)))
    }
}
