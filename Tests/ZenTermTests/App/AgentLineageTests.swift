import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AgentLineageTests {
    private typealias Pane = (parent: Int?, runsAgent: Bool)

    private func losing(_ closing: Set<Int>, parent: Int?, in panes: [Int: Pane]) -> [Int] {
        AgentLineage.floatsLosingAgents(floats: [(token: 3, parent: parent)], closing: closing) { panes[$0] }
    }

    @Test func aFloatClosesOnceTheClosedPaneWasTheLastAgentAboveIt() {
        let panes: [Int: Pane] = [1: (nil, true), 2: (1, false)]
        #expect(losing([1], parent: 2, in: panes) == [3])
        #expect(losing([1], parent: 2, in: [2: (1, false)]) == [3])
        #expect(losing([2], parent: 2, in: panes) == [3])
    }

    @Test func aFloatStaysUnderALiveAgent_orWhenTheClosedPaneIsNotAboveIt() {
        #expect(losing([1], parent: 2, in: [1: (nil, true), 2: (1, true)]).isEmpty)
        #expect(losing([7], parent: 2, in: [1: (nil, true), 2: (1, false), 7: (nil, true)]).isEmpty)
        #expect(losing([7], parent: 2, in: [2: (nil, false), 7: (nil, true)]).isEmpty)
        #expect(losing([1], parent: nil, in: [1: (nil, true)]).isEmpty)
    }
}
