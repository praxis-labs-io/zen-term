import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneFlightInputTests {
    @Test func onlyPointsWhereTheCardsDisagreeAreAmbiguous() {
        let left = CGRect(x: 0, y: 0, width: 100, height: 100)
        let right = CGRect(x: 110, y: 0, width: 100, height: 100)
        let still = CGRect(x: 0, y: 110, width: 210, height: 100)
        let model = [1: left, 2: right, 3: still]
        let swapping = [1: right, 2: left, 3: still]
        let crossing = [1: left.offsetBy(dx: 55, dy: 0), 2: right.offsetBy(dx: -55, dy: 0), 3: still]
        #expect(PaneFlightInput.disagrees(at: CGPoint(x: 20, y: 20), settled: model, drawn: swapping))
        #expect(PaneFlightInput.disagrees(at: CGPoint(x: 60, y: 20), settled: model, drawn: crossing))
        #expect(!PaneFlightInput.disagrees(at: CGPoint(x: 20, y: 120), settled: model, drawn: swapping))
        #expect(!PaneFlightInput.disagrees(at: CGPoint(x: 20, y: 20), settled: model, drawn: model))
    }

    @Test func overlapCanMoveAControlUnderThePointerWithoutChangingThePane() {
        let drawn = CGRect(x: 20, y: 0, width: 160, height: 200)
        let settled = CGRect(x: 0, y: 0, width: 120, height: 140)
        let point = CGPoint(x: 95, y: 115)
        #expect(drawn.contains(point) && settled.contains(point))
        #expect(PaneFlightInput.disagrees(at: point, settled: [1: settled], drawn: [1: drawn]))
    }

    @Test func aBlockedPressDropsOnlyItsOwnDragAndRelease() {
        var input = PaneFlightInput()
        func press(_ button: Int, ambiguous: Bool) -> Bool { input.press(button, ambiguous: ambiguous) }
        func release(_ button: Int) -> Bool { input.release(button) }
        #expect(press(0, ambiguous: true))
        #expect(!press(1, ambiguous: false))
        #expect(input.drag(0))
        #expect(!input.drag(1))
        #expect(release(0))
        #expect(!release(1))
        #expect(!press(0, ambiguous: false))
        #expect(!input.drag(0))
        #expect(!release(0))
    }

    @Test func anAmbiguousScrollDoesNotRestartUnderMomentumAfterTheCardsLand() {
        var input = PaneFlightInput()
        func scroll(_ phase: NSEvent.Phase = [], momentum: NSEvent.Phase = [], ambiguous: Bool = false) -> Bool {
            input.scroll(phase: phase, momentum: momentum, ambiguous: ambiguous)
        }
        #expect(scroll(.mayBegin, ambiguous: true))
        #expect(scroll(.began))
        #expect(scroll(.changed))
        #expect(scroll(.ended))
        #expect(scroll(momentum: .began))
        #expect(scroll(momentum: .ended))
        #expect(!scroll(.began))
        #expect(!scroll(.changed))
        #expect(scroll(ambiguous: true))
        #expect(!scroll())
    }
}
