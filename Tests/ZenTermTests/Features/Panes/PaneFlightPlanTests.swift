import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneFlightPlanTests {
    private let left = CGRect(x: 0, y: 0, width: 300, height: 400)
    private let right = CGRect(x: 310, y: 0, width: 300, height: 400)

    @Test func aMissingOrInvalidPrimaryEndpointDoesNotAnimateNeighbors() {
        let old = [1: left, 2: right]
        for new in [[2: left], [1: .zero, 2: left], [1: .infinite, 2: left]] {
            #expect(PaneFlightPlan.steps(from: old, to: new, moving: 1).isEmpty)
        }
        #expect(PaneFlightPlan.steps(from: [2: right], to: [1: right, 2: left], moving: 1).isEmpty)
    }

    @Test func aNestedRearrangementLiftsOnlyTheMovingPaneAndIncludesResizedNeighbors() {
        let resized = CGRect(x: 310, y: 0, width: 380, height: 400)
        let stationary = CGRect(x: 0, y: 410, width: 690, height: 200)
        let steps = PaneFlightPlan.steps(
            from: [1: left, 2: right, 3: stationary, 4: left],
            to: [1: right, 2: resized, 3: stationary, 5: left],
            moving: 1
        )
        #expect(
            steps.sorted { $0.token < $1.token } == [
                .init(token: 1, start: left, end: right, lifts: true),
                .init(token: 2, start: right, end: resized, lifts: false),
            ])
    }

    @Test func theVisibleOccupantLeadsWhenTheOtherOccupantHasNoVisibleEndpoint() {
        let step = PaneFlightPlan.Step(token: 2, start: right, end: left, lifts: true)
        #expect(PaneFlightPlan.steps(from: [2: right], to: [1: right, 2: left], moving: 1, fallback: 2) == [step])
        #expect(PaneFlightPlan.steps(from: [1: left, 2: right], to: [2: left], moving: 1, fallback: 2) == [step])
        #expect(PaneFlightPlan.steps(from: [2: right], to: [1: right], moving: 1, fallback: 2).isEmpty)
        let exchange = PaneFlightPlan.steps(
            from: [1: left, 2: right], to: [1: right, 2: left], moving: 1, fallback: 2)
        #expect(exchange.filter(\.lifts).map(\.token) == [1])
    }

    @Test func aSettledLayoutDoesNotAnimate() {
        let frames = [1: left, 2: right]
        #expect(PaneFlightPlan.steps(from: frames, to: frames, moving: 1).isEmpty)
    }
}
