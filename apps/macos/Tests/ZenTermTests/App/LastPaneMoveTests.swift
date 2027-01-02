import Testing
import ZenTermCore
import ZenTermTestSupport

@MainActor
@Suite(.leakChecked)
struct LastPaneMoveTests {
    struct Case: Sendable {
        let beside: Bool
        var running = false
        var window = false
        var others: UInt32 = 0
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
            closesWindow: c.window, closesOtherWindows: c.others, isRunning: c.running)
        let otherwise: LastPaneMove = c.beside ? .refused : .closesTab

        #expect(
            lastPaneMove(toNewTabBeside: c.beside, staysInTab: false, stakes: stakes)
                == (c.keeps ? .keepsTab : otherwise))
    }

    @Test func aTabThatKeepsThePaneInAFloatStays() {
        let stakes = CloseStakes(
            closesWindow: false, closesOtherWindows: 0, isRunning: false)

        #expect(lastPaneMove(toNewTabBeside: false, staysInTab: true, stakes: stakes) == .keepsTab)
    }
}
