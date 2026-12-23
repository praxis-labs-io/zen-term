import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct LastPaneMoveTests {
    struct Case: Sendable {
        let beside: Bool
        var running = false
        var window = false
        var others = 0
        let keeps: Bool
    }

    @Test(arguments: [
        Case(beside: true, running: true, keeps: true),
        Case(beside: false, running: true, keeps: true),
        Case(beside: true, others: 1, keeps: true),
        Case(beside: true, keeps: false),
        Case(beside: false, keeps: false),
        Case(beside: true, window: true, keeps: false),
    ])
    func theTabStaysOnlyWhenClosingItWouldStopSomething(_ c: Case) {
        let stakes = CloseStakes(
            closesWindow: c.window, closesOtherWindows: c.others, isRunning: c.running, panes: [], floats: [])
        let otherwise: LastPaneMove = c.beside ? .refused : .closesTab

        #expect(LastPaneMove.outcome(toNewTabBeside: c.beside, stakes: stakes) == (c.keeps ? .keepsTab : otherwise))
    }

    @Test func aTabThatKeepsThePaneInAFloatStays() {
        let stakes = CloseStakes(
            closesWindow: false, closesOtherWindows: 0, isRunning: false, panes: [], floats: [])

        #expect(LastPaneMove.outcome(toNewTabBeside: false, staysInTab: true, stakes: stakes) == .keepsTab)
    }
}
