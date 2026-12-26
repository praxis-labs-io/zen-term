import AppKit
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedMotion)
@MainActor
final class PaneDragTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private var dropped: [PaneDrag.Target] = []
    private let landing = PaneDrag.Answer(
        target: .slot(.rootEdge(.left)),
        shows: PaneDropMark(shape: .line(CGRect(x: 0, y: 0, width: 2, height: 600))))
    private let refusal = PaneDrag.Answer(
        target: .slot(.rootEdge(.right)),
        shows: PaneDropMark(
            shape: .line(CGRect(x: 798, y: 0, width: 2, height: 600)), label: PaneDropMark.noRoom, tone: .refused))
    private var inHand = CGRect(x: 300, y: 0, width: 200, height: 600)

    private func drag() -> PaneDrag {
        PaneDrag(
            over: host, dimming: { [weak self] _ in self?.inHand },
            answer: { [landing, refusal] point, _ in
                if point.x < 100 { return landing }
                return point.x > 700 ? refusal : nil
            },
            drop: { [weak self] in self?.dropped.append($0) })
    }

    @Test func theMarkFollowsWhatLiesUnderThePointer_andThePaneInHandStaysDimmed() {
        let drag = drag()
        #expect(drag.dimmed == inHand)
        drag.move(to: NSPoint(x: 50, y: 300))
        #expect(drag.mark == landing.shows)
        drag.move(to: NSPoint(x: 400, y: 300))
        #expect(drag.mark == nil)
        drag.move(to: NSPoint(x: 750, y: 300))
        #expect(drag.mark == refusal.shows)
        #expect(drag.dimmed == inHand)
        inHand = CGRect(x: 300, y: 0, width: 200, height: 300)
        drag.move(to: NSPoint(x: 400, y: 300))
        #expect(drag.dimmed == inHand, "the dim follows a layout that reflows under the drag")
        drag.cancel()
    }

    @Test func leavingThePanesShowsNoMark() {
        let drag = drag()
        drag.move(to: NSPoint(x: 50, y: 300))
        drag.leave()
        #expect(drag.mark == nil)
        drag.move(to: NSPoint(x: 50, y: 300))
        #expect(drag.mark == landing.shows)
        drag.cancel()
    }

    @Test func aReleaseOverAMarkedSlotDropsThere() {
        let drag = drag()
        drag.move(to: NSPoint(x: 400, y: 300))
        drag.end(at: NSPoint(x: 50, y: 300))
        #expect(dropped == [landing.target])
        #expect(drag.isOver)
    }

    @Test func aReleaseOverARefusedTargetOrOverNothingDropsNothing() {
        drag().end(at: NSPoint(x: 750, y: 300))
        drag().end(at: NSPoint(x: 400, y: 300))
        #expect(dropped.isEmpty)
    }

    @Test func aCancelledDragDropsNothingLater() {
        let drag = drag()
        drag.move(to: NSPoint(x: 50, y: 300))
        drag.cancel()
        #expect(drag.isOver)
        drag.end(at: NSPoint(x: 50, y: 300))
        #expect(dropped.isEmpty)
    }

    @Test(arguments: [50, 750])
    func aMoveShowsTheClosedHand_andTheReleaseLeavesTheCursorAlone(releaseX: CGFloat) {
        let drag = drag()
        drag.move(to: NSPoint(x: 400, y: 300))
        #expect(NSCursor.current == .closedHand)
        NSCursor.arrow.set()
        drag.end(at: NSPoint(x: releaseX, y: 300))
        #expect(NSCursor.current == .arrow)
    }
}
