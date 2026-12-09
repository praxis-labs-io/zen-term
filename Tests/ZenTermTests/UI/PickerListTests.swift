import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PickerListTests {
    private static let themes = PickerList.Catalog(
        titles: ["Gruvbox Dark", "Gruvbox Light", "Nord", "Rosé Pine", "Tokyo Night"], opening: 0)

    private static func opened(_ catalog: PickerList.Catalog = themes) -> PickerList {
        var list = PickerList()
        list.open(catalog)
        return list
    }

    private static func titles(_ list: PickerList) -> [String] { list.visible.map { list.catalog.titles[$0] } }

    @Test func aQuery_listsOnlyItsMatches() {
        var list = Self.opened()

        _ = list.type("nor", in: Self.themes)

        #expect(list.query == "nor")
        #expect(Self.titles(list) == ["Nord"])
    }

    @Test func aFuzzyQuery_matchesTheWayThePaletteDoes() {
        let catalog = PickerList.Catalog(titles: [".env", "node_modules", "config/credentials/development.key"])
        var list = Self.opened(catalog)

        _ = list.type("cr", in: catalog)

        #expect(list.visible == [2])
    }

    @Test func clearingTheQuery_restoresTheWholeList() {
        var list = Self.opened()
        _ = list.type("nor", in: Self.themes)

        let redraw = list.type("", in: Self.themes)

        #expect(redraw == .rows)
        #expect(list.visible == [0, 1, 2, 3, 4])
    }

    @Test func aShorterQuery_widensTheListAgain() {
        let catalog = PickerList.Catalog(titles: [".env", "node_modules"])
        var list = Self.opened(catalog)
        _ = list.type("n", in: catalog)
        #expect(list.visible == [1, 0])

        _ = list.type("", in: catalog)

        #expect(list.visible == [0, 1])
    }

    @Test func theHighlightStopsAtTheEnds() {
        var first = Self.opened()
        _ = first.move(-1)
        #expect(first.pick == 0, "Up wrapped from the first row")

        var last = Self.opened(PickerList.Catalog(titles: Self.themes.titles, opening: 4))
        _ = last.move(1)
        #expect(last.pick == 4, "Down wrapped from the last row")
    }

    @Test func aFilteredPick_isTheItemsOwnIndex_notItsPosition() {
        var list = Self.opened()

        _ = list.type("tok", in: Self.themes)

        #expect(list.pick == 4)
    }

    @Test func aQueryWithNoMatches_picksNothing() {
        var list = Self.opened()

        _ = list.type("zzz", in: Self.themes)

        #expect(list.visible == [])
        #expect(list.pick == nil)
    }

    @Test func aQuery_highlightsTheTopMatch_evenWhenTheOpeningItemStillMatches() {
        var list = Self.opened()

        _ = list.type("o", in: Self.themes)

        #expect(list.visible.contains(0), "the opening item has to survive the query: \(list.visible)")
        #expect(list.visible.first != 0, "the opening item has to rank below the top match: \(list.visible)")
        #expect(list.pick == list.visible.first)
    }

    @Test func clearingTheQuery_returnsTheHighlightToTheOpeningItem() {
        let catalog = PickerList.Catalog(titles: Self.themes.titles, opening: 2)
        var list = Self.opened(catalog)
        _ = list.type("g", in: catalog)
        #expect(list.highlighted != 2, "the query has to move the highlight off the opening item")

        _ = list.type("", in: catalog)

        #expect(list.pick == 2)
    }

    @Test func movingWalksOnlyWhatTheQueryAdmits() {
        let catalog = PickerList.Catalog(titles: [".env", "node_modules", "nested"])
        var list = Self.opened(catalog)
        _ = list.type("nes", in: catalog)
        let admitted = list.visible
        #expect(!admitted.contains(0), ".env is filtered out: \(admitted)")
        #expect(admitted.count > 1, "the query has to leave more than one row to walk")

        _ = list.move(1)

        #expect(list.pick == admitted[1])
    }

    @Test func reopening_startsWithNoQuery() {
        let catalog = PickerList.Catalog(titles: [".env", "node_modules"])
        var list = Self.opened(catalog)
        _ = list.type("n", in: catalog)
        list.close()

        list.open(catalog)

        #expect(list.query == "")
        #expect(list.visible == [0, 1])
    }

    @Test func aRestingOrder_listsOnlyItsItems_untilAQueryReachesTheRest() {
        let catalog = PickerList.Catalog(titles: ["one", "two", "three"], restingOrder: [2, 0])
        var list = Self.opened(catalog)
        #expect(list.visible == [2, 0])

        _ = list.type("two", in: catalog)

        #expect(list.visible == [1])
    }

    @Test func pointingAtARow_highlightsIt_onlyWhenItIsListed() {
        var list = Self.opened()
        _ = list.type("gruv", in: Self.themes)

        let moved = list.point(at: 1)
        let movedAgain = list.point(at: 1)
        let movedOffList = list.point(at: 2)

        #expect(moved)
        #expect(!movedAgain, "pointing at the highlighted row changes nothing")
        #expect(!movedOffList, "Nord is filtered out")
        #expect(list.highlighted == 1)
    }

    @Test func aReload_keepsTheHighlightOnTheKeptItem() {
        var list = Self.opened(PickerList.Catalog(titles: ["alpha", "beta", "gamma"], opening: 0))
        _ = list.move(1)
        _ = list.move(1)
        #expect(list.highlighted == 2)

        list.reload(PickerList.Catalog(titles: ["alpha", "beta main", "gamma"], opening: 0), keeping: 2)

        #expect(list.highlighted == 2)
    }

    @Test func aReloadThatDropsTheKeptItem_returnsToTheOpeningItem() {
        var list = Self.opened(PickerList.Catalog(titles: ["alpha", "beta", "gamma"], opening: 0))
        _ = list.move(1)

        list.reload(PickerList.Catalog(titles: ["alpha", "gamma"], opening: 0), keeping: nil)

        #expect(list.highlighted == 0)
    }
}
