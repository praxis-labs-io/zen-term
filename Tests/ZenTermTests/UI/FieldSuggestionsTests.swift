import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct FieldSuggestionsTests {
    private func suggestions(
        _ branches: Set<String> = ["main", "feature/zen-454", "feature/zen-481", "refactor/flags"],
        notes: [String: String] = [:]
    ) -> FieldSuggestions {
        var suggestions = FieldSuggestions(leading: .symbol("arrow.branch"))
        suggestions.setSuggestions(branches.sorted(), notes: notes)
        return suggestions
    }

    @Test func aQuery_listsTheBranchesItMatches() {
        var list = suggestions()

        list.query("zen")

        #expect(list.isOpen)
        #expect(list.matches == ["feature/zen-454", "feature/zen-481"])
    }

    @Test func anEmptyQuery_andATiedScore_keepTheOrderTheyWereGiven() {
        var list = FieldSuggestions(leading: .process(.host))
        list.setSuggestions(["pro-box", "air", "old-box"])

        list.query("")
        #expect(list.matches == ["pro-box", "air", "old-box"])

        list.query("box")
        #expect(list.matches == ["pro-box", "old-box"])
    }

    @Test func anExactMatch_leadsTheList_overAnEqualScoreThatSortsFirst() {
        var list = suggestions(["MAIN-old", "main"])

        list.query("main")

        #expect(list.matches == ["main", "MAIN-old"])
    }

    @Test func aQueryThatIsAlreadyTheOnlyMatch_closesTheList() {
        var list = suggestions()

        list.query("feature/zen-454")

        #expect(!list.isOpen)
    }

    @Test func anExactMatchWithOtherCandidates_keepsTheList() {
        var list = suggestions(["main", "main-ish"])

        list.query("main")

        #expect(list.isOpen)
        #expect(list.matches.first == "main")
    }

    @Test func aQueryThatMatchesNothing_closesTheList() {
        var list = suggestions()
        list.query("zen")

        list.query("qqqq")

        #expect(!list.isOpen)
        #expect(list.matches.isEmpty)
    }

    @Test func downMovesTheHighlight_andTheArrowsStopAtTheEnds() {
        var list = suggestions()
        list.query("zen")

        let upStayed = list.keepsArrow(-1, query: "zen")
        #expect(upStayed)
        #expect(list.highlightedSuggestion == "feature/zen-454", "Up wrapped from the first branch")
        _ = list.keepsArrow(1, query: "zen")
        let downStayed = list.keepsArrow(1, query: "zen")
        #expect(downStayed)
        #expect(list.highlightedSuggestion == "feature/zen-481", "Down wrapped from the last branch")
        #expect(list.isOpen)
    }

    @Test func anArrowWithNothingListed_leavesTheField() {
        var list = suggestions()
        list.query("qqqq")

        let down = list.keepsArrow(1, query: "qqqq")
        let up = list.keepsArrow(-1, query: "")

        #expect(!down)
        #expect(!up, "Up never opens the list")
    }

    @Test func downOnAnEmptyQuery_opensTheWholeList() {
        var list = suggestions()

        let opened = list.keepsArrow(1, query: "")

        #expect(opened)
        #expect(list.isOpen)
        #expect(list.matches.count == 4)
    }

    @Test func pick_isTheHighlightedBranch_untilTheListCloses() {
        var list = suggestions()
        list.query("zen")
        _ = list.keepsArrow(1, query: "zen")

        #expect(list.pick == "feature/zen-481")

        list.close()

        #expect(!list.isOpen)
        #expect(list.pick == nil, "a closed list has nothing to pick")
        #expect(list.highlightedSuggestion == nil, "a closed list keeps no branches")
    }

    @Test func aHeldBranch_keepsItsRowAndItsNote() {
        let worktree = NewWorktreeOverlay.branchNote(for: .worktree(URL(fileURLWithPath: "/tmp/wt")))
        let checkout = NewWorktreeOverlay.branchNote(for: .mainCheckout(URL(fileURLWithPath: "/tmp/repo")))
        var list = suggestions(
            ["feature/zen-454", "feature/zen-481"],
            notes: ["feature/zen-454": worktree, "feature/zen-481": checkout])

        list.query("zen")

        #expect(list.rows.map(\.title) == ["feature/zen-454", "feature/zen-481"])
        #expect(list.rows[0].note?.contains("has a worktree") == true)
        #expect(list.rows[1].note?.contains("main checkout") == true)
    }
}
