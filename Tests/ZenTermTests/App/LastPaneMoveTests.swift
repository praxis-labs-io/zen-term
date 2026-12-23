import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LastPaneMoveTests {
    @Test(arguments: [
        (true, true, LastPaneMove.keepsTab), (true, false, .refused),
        (false, true, .keepsTab), (false, false, .closesTab),
    ])
    func theTabStaysWhenClosingItWouldStopSomething(
        toNewTabBeside: Bool, closingStopsSomething: Bool, expected: LastPaneMove
    ) {
        #expect(
            LastPaneMove.outcome(toNewTabBeside: toNewTabBeside, closingStopsSomething: closingStopsSomething)
                == expected)
    }
}
