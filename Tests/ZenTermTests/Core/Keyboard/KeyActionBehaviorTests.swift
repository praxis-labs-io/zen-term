import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct KeyActionBehaviorTests {
    @Test func theDirectMovesAPaneInScratchTakesRunWhileItShows() {
        let moves = commandActions(floatIds: ToolFloatCatalog.all.map(\.id)).filter(\.movesShownScratch)
        #expect(
            moves.map { $0.token() }.sorted() == [
                "move_pane_to_float", "move_pane_to_layout", "move_pane_to_scratch",
            ])
    }

    @Test func aFloatRefusesAPaneMoveUnlessScratchShows() {
        #expect(KeyAction.command(.movePaneToLayout).overFloat(showingScratch: true) == .runs)
        #expect(KeyAction.command(.movePaneToLayout).overFloat(showingScratch: false) == .refused)
        #expect(KeyAction.command(.movePaneLeft).overFloat(showingScratch: true) == .refused)
    }

    @Test func aFloatClosesOnClosePane_hidesUnderACard_andLetsATabCommandRun() {
        #expect(KeyAction.command(.closePane).overFloat(showingScratch: false) == .closesFloat)
        #expect(KeyAction.command(.toggleCommandPalette).overFloat(showingScratch: false) == .hidesFloat)
        #expect(KeyAction.selectTab(2).overFloat(showingScratch: false) == .runs)
        #expect(KeyAction.command(.createWorktree).overFloat(showingScratch: false) == .ignored)
    }
}
