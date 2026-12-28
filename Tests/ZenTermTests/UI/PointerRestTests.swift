import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class PointerRestTests {
    private var pointer = NSPoint(x: -500, y: -500)

    init() {
        PointerRest.pointerLocation = { [weak self] in self?.pointer ?? .zero }
        _ = PointerRest.claimPointerMove()
        pointer = NSPoint(x: 100, y: 100)
        PointerRest.restUntilPointerMoves()
    }

    isolated deinit {
        PointerRest.pointerLocation = { NSPoint(x: 5000, y: 5000) }
        _ = PointerRest.claimPointerMove()
        PointerRest.pointerLocation = { NSEvent.mouseLocation }
    }

    @Test func aDriftUnderTheDistance_keepsThePointerResting() {
        pointer.x += 0.23
        pointer.y -= 0.23

        #expect(PointerRest.isResting)
        #expect(!PointerRest.claimPointerMove())
        #expect(PointerRest.isResting)
    }

    @Test func aMovePastTheDistance_endsTheRest() {
        pointer.y += 10

        #expect(!PointerRest.isResting)
        #expect(PointerRest.claimPointerMove())
        pointer.y -= 10
        #expect(!PointerRest.isResting, "a claimed move ends the rest for good")
    }

    @Test func smallStepsAddUp_evenWithAKeyHeld() {
        var claimedAfter: Int?
        for step in 1...100 where claimedAfter == nil {
            pointer.x += 0.23
            if PointerRest.claimPointerMove() { claimedAfter = step }
            PointerRest.restUntilPointerMoves()
        }

        #expect((claimedAfter ?? 0) > 5, "a few steps are still a drift")
        #expect(claimedAfter != nil, "a slow move takes over")
    }

    @Test func aKeyAfterAMove_restsAtTheNewPlace() {
        pointer.x += 50
        PointerRest.restUntilPointerMoves()

        #expect(PointerRest.isResting)
        pointer.x += 0.23
        #expect(PointerRest.isResting)
    }
}
