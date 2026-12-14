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
        var suggestions = FieldSuggestions()
        suggestions.setSections([section(nil, branches.sorted(), notes: notes)])
        return suggestions
    }

    private func section(_ caption: String?, _ items: [String], notes: [String: String] = [:], from first: Int = 0)
        -> FieldSuggestions.Section
    {
        FieldSuggestions.Section(
            caption: caption,
            suggestions: items.enumerated().map { index, item in
                FieldSuggestions.Suggestion(
                    id: first + index, text: item, row: ListRow.Content(title: item, note: notes[item]))
            })
    }

    private func texts(_ list: FieldSuggestions) -> [String] { list.matches.map(\.text) }

    @Test func aQuery_listsTheBranchesItMatches() {
        var list = suggestions()

        list.query("zen")

        #expect(list.isOpen)
        #expect(texts(list) == ["feature/zen-454", "feature/zen-481"])
    }

    @Test func anEmptyQuery_andATiedScore_keepTheOrderTheyWereGiven() {
        var list = FieldSuggestions()
        list.setSections([section(nil, ["pro-box", "air", "old-box"])])

        list.query("")
        #expect(texts(list) == ["pro-box", "air", "old-box"])

        list.query("box")
        #expect(texts(list) == ["pro-box", "old-box"])
    }

    @Test func anExactMatch_leadsTheList_overAnEqualScoreThatSortsFirst() {
        var list = suggestions(["MAIN-old", "main"])

        list.query("main")

        #expect(texts(list) == ["main", "MAIN-old"])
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
        #expect(texts(list).first == "main")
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
        #expect(list.highlightedSuggestion?.text == "feature/zen-454", "Up wrapped from the first branch")
        _ = list.keepsArrow(1, query: "zen")
        let downStayed = list.keepsArrow(1, query: "zen")
        #expect(downStayed)
        #expect(list.highlightedSuggestion?.text == "feature/zen-481", "Down wrapped from the last branch")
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

        #expect(list.pick?.text == "feature/zen-481")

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

        #expect(list.matches.map(\.row.title) == ["feature/zen-454", "feature/zen-481"])
        #expect(list.matches[0].row.note?.contains("has a worktree") == true)
        #expect(list.matches[1].row.note?.contains("main checkout") == true)
    }

    @Test func aQuery_keepsEachSectionsMatchesUnderItsCaption_andDropsASectionWithNone() {
        var list = FieldSuggestions()
        list.setSections([
            section("This Pane", ["docs start", "settings"]),
            section("Open Pages", ["projects", "docs api"], from: 2),
        ])

        list.query("")
        #expect(list.shown.map(\.caption) == ["This Pane", "Open Pages"])

        list.query("docs")
        #expect(list.shown.map(\.caption) == ["This Pane", "Open Pages"])
        #expect(list.shown.map { $0.suggestions.map(\.text) } == [["docs start"], ["docs api"]])
        #expect(list.matches.map(\.id) == [0, 3], "the highlight walks the rows across the sections")

        list.query("proj")
        #expect(list.shown.map(\.caption) == ["Open Pages"])
    }

    @Test func aListThatHighlightsNothingAtFirst_picksNothingUntilAnArrowMoves() {
        var list = FieldSuggestions(highlightsFirstMatch: false)
        list.setSections([section("This Pane", ["docs start", "settings"])])

        list.query("")
        #expect(list.isOpen)
        #expect(list.pick == nil, "Return submits what was typed")

        _ = list.keepsArrow(1, query: "")
        #expect(list.pick?.text == "docs start")
        _ = list.keepsArrow(1, query: "")
        #expect(list.pick?.text == "settings")

        list.query("set")
        #expect(list.pick == nil, "typing drops the highlight")
        _ = list.keepsArrow(-1, query: "set")
        #expect(list.pick?.text == "settings", "Up starts from the last row")
    }
}
