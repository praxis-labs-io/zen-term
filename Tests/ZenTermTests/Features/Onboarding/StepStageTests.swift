import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .scopedAppConfig, ReducedMotion(enabled: false))
struct StepStageTests {
    private let landings = MotionLandings()
    private let stage = StepStage()

    init() {
        Motion.landing = landings.hold
    }

    private func pair() -> StepPair { StepPair(StepIdea(icon: "bot", title: "Step", text: "Text"), piece: NSView()) }

    @Test func aStepTurnedMidMoveLeavesOnePairOnceEveryMoveLands() {
        let pairs = [pair(), pair(), pair()]
        stage.show(pairs[0], nil)
        #expect(pairs[0].cards.allSatisfy { !$0.isMoving })
        stage.show(pairs[1], .on)
        stage.show(pairs[2], .back)
        #expect(stage.pair === pairs[2])
        #expect(stage.leaving.count == 2)
        #expect(pairs[2].cards.allSatisfy { $0.isMoving && !$0.isLeaving })
        #expect(pairs[1].cards.allSatisfy { $0.isLeaving })
        landings.land()
        #expect(stage.leaving.isEmpty)
        let areUp = pairs.map { $0.cards.allSatisfy { $0.superview === stage } }
        #expect(areUp == [false, false, true])
    }

    @Test func reduceMotionMovesNothing() {
        Motion.isReduceMotionEnabled = { true }
        stage.show(pair(), nil)
        let next = pair()
        stage.show(next, .on)
        #expect(next.cards.allSatisfy { !$0.isMoving })
        landings.discard()
    }
}
