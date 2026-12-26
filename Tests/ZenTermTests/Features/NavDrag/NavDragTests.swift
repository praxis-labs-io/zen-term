import AppKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedMotion)
@MainActor
final class NavDragTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let clock = ManualClock()
    private var shown: [NavDropPlan.Place] = []
    private let frame = CGRect(x: 0, y: 0, width: 100, height: 20)

    private func drag() -> NavDrag {
        NavDrag(
            over: host, clock: clock,
            answer: { [frame] point in
                guard point.x < 200 else { return NavDropPlan.Answer() }
                let place = NavDropPlan.Place.tab(TabID(point.x < 100 ? 1 : 2))
                return NavDropPlan.Answer(shows: .takes(frame), drop: .into(place), holds: place)
            },
            show: { [weak self] in self?.shown.append($0) })
    }

    private func point(_ x: CGFloat) -> NSPoint { NSPoint(x: x, y: 300) }

    @Test func aPlaceShowsOnceThePointerRestsOnIt_andOnlyOnce() {
        let drag = drag()
        drag.move(to: point(10))
        clock.advance(by: Motion.dragHold - 0.01)
        drag.move(to: point(20))
        #expect(shown.isEmpty)
        clock.advance(by: 0.01)
        #expect(shown == [.tab(TabID(1))], "moving inside one place does not start the wait again")
        drag.move(to: point(30))
        clock.advance(by: Motion.dragHold * 2)
        #expect(shown.count == 1)
    }

    @Test func aPlaceThePointerLeavesDoesNotShow() {
        let drag = drag()
        drag.move(to: point(10))
        clock.advance(by: Motion.dragHold / 2)
        drag.move(to: point(110))
        clock.advance(by: Motion.dragHold * 0.75)
        #expect(shown.isEmpty, "the second place starts its own wait")
        drag.move(to: point(500))
        clock.advance(by: Motion.dragHold * 2)
        #expect(shown.isEmpty)
    }

    @Test func theReleaseGivesWhatLiesUnderIt_andTheMarkFollowsThePointer() {
        let drag = drag()
        drag.move(to: point(10))
        #expect(drag.shown == .takes(frame))
        drag.move(to: point(500))
        #expect(drag.shown == .nothing)
        #expect(drag.end(at: point(110)) == .into(.tab(TabID(2))))
        #expect(drag.end(at: point(500)) == nil)
    }

    @Test func aDragThatEndsShowsNothingLater() {
        var drag: NavDrag? = drag()
        drag?.move(to: point(10))
        drag = nil
        #expect(!clock.hasPendingWork)
    }

    @Test(arguments: [10, 500])
    func aMoveShowsTheClosedHand_andTheReleaseLeavesTheCursorAlone(releaseX: CGFloat) {
        let drag = drag()
        drag.move(to: point(400))
        #expect(NSCursor.current == .closedHand)
        NSCursor.arrow.set()
        _ = drag.end(at: point(releaseX))
        #expect(NSCursor.current == .arrow)
    }
}
