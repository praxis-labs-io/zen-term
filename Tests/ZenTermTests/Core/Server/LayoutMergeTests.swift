import Foundation
import LayoutKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutMergeTests {
    typealias Workspace = LayoutDocument.Workspace
    typealias Tab = LayoutDocument.Tab

    private static func tab(_ cwd: String, key: UUID = UUID()) -> Tab {
        Tab(
            key: key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: cwd)),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
    }

    private static func workspace(
        _ folder: String, name: String? = nil, pinnedName: String? = nil, tabs: [Tab]? = nil
    ) -> Workspace {
        Workspace(
            key: UUID(), folder: folder, configured: false, name: name, pinnedName: pinnedName, worktree: nil,
            tabs: tabs ?? [tab(folder)])
    }

    private static func renamed(_ workspace: Workspace, name: String?, pinnedName: String?) -> Workspace {
        Workspace(
            key: workspace.key, folder: workspace.folder, configured: workspace.configured, name: name,
            pinnedName: pinnedName, worktree: workspace.worktree, tabs: workspace.tabs)
    }

    private static func split(_ tab: Tab) -> Tab {
        var tab = tab
        tab.panes = .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: .leaf(LayoutDocument.Terminal(cwd: "/new")))
        return tab
    }

    private static func merged(base: [Workspace], mine: [Workspace], stored: [Workspace]) -> [Workspace] {
        LayoutMerge.merged(
            base: LayoutDocument(workspaces: base), mine: LayoutDocument(workspaces: mine),
            stored: LayoutDocument(workspaces: stored)
        ).workspaces
    }

    private static func moving(_ tab: Tab, to target: Workspace, in workspaces: [Workspace]) -> [Workspace] {
        workspaces.compactMap { workspace in
            var workspace = workspace
            workspace.tabs.removeAll { $0.key == tab.key }
            if workspace.key == target.key { workspace.tabs.append(tab) }
            return workspace.tabs.isEmpty ? nil : workspace
        }
    }

    private static func holders(of tab: Tab, in workspaces: [Workspace]) -> [UUID] {
        workspaces.flatMap { workspace in workspace.tabs.filter { $0.key == tab.key }.map { _ in workspace.key } }
    }

    @Test(arguments: [false, true])
    func aTabMovedToAnotherWorkspaceHere_endsInThatWorkspaceAlone(isItsSourcesLastTab: Bool) {
        let moved = Self.tab("/moved")
        let source = Self.workspace("/source", tabs: isItsSourcesLastTab ? [moved] : [Self.tab("/stays"), moved])
        let target = Self.workspace("/target")
        let base = [source, target]
        let mine = Self.moving(moved, to: target, in: base)
        var elsewhere = moved
        elsewhere.name = "renamed elsewhere"
        let renamed = base.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.map { $0.key == moved.key ? elsewhere : $0 }
            return workspace
        }

        for stored in [base, renamed] {
            let merged = Self.merged(base: base, mine: mine, stored: stored)

            #expect(Self.holders(of: moved, in: merged) == [target.key])
            #expect(merged.contains { $0.key == source.key } == !isItsSourcesLastTab)
        }
    }

    @Test func aPaneAddedElsewhereToAMovedTab_staysBehindInASecondTabOfTheSameKey() {
        let moved = Self.tab("/moved")
        let source = Self.workspace("/source", tabs: [Self.tab("/stays"), moved])
        let target = Self.workspace("/target")
        var split = source
        split.tabs[1] = Self.split(moved)

        let merged = Self.merged(
            base: [source, target], mine: Self.moving(moved, to: target, in: [source, target]),
            stored: [split, target])

        #expect(Self.holders(of: moved, in: merged) == [source.key, target.key])
        #expect(merged.first?.tabs.last?.panes.terminals.map(\.cwd) == ["/new"])
    }

    private let a = workspace("/a")
    private let b = workspace("/b")
    private let c = workspace("/c")
    private let d = workspace("/d")

    @Test func withNoChangeHere_theStoredCopyStands() {
        let stored = [c, b, a, d]

        #expect(Self.merged(base: [a, b, c], mine: [a, b, c], stored: stored) == stored)
    }

    @Test func withNoChangeElsewhere_thisMacsLayoutStands() {
        let mine = [c, a, d]

        #expect(Self.merged(base: [a, b, c], mine: mine, stored: [a, b, c]) == mine)
    }

    @Test func workspacesStartFromTheStoredOrder_andOneAddedHereGoesAfterTheWorkspaceBeforeItHere() {
        let merged = Self.merged(base: [a, b], mine: [a, c, b], stored: [b, a, d])

        #expect(merged.map(\.folder) == ["/b", "/a", "/c", "/d"])
    }

    @Test func aWorkspaceAddedFirstHereGoesFirst() {
        let merged = Self.merged(base: [a, b], mine: [c, a, b], stored: [a, b, d])

        #expect(merged.map(\.folder) == ["/c", "/a", "/b", "/d"])
    }

    @Test func aWorkspaceRemovedHereIsRemoved_andOneAddedElsewhereStays() {
        let merged = Self.merged(base: [a, b], mine: [a], stored: [a, b, d])

        #expect(merged.map(\.folder) == ["/a", "/d"])
    }

    @Test func aWorkspaceMovedHereGoesToItsNewPlace_amongWorkspacesAddedElsewhere() {
        let merged = Self.merged(base: [a, b, c], mine: [b, c, a], stored: [a, d, b, c])

        #expect(merged.map(\.folder) == ["/d", "/b", "/c", "/a"])
    }

    @Test func aReorderHereAndAReorderElsewhereBothLand() {
        let merged = Self.merged(base: [a, b, c, d], mine: [b, a, c, d], stored: [a, b, d, c])

        #expect(merged.map(\.folder) == ["/b", "/a", "/d", "/c"])
    }

    private static func configured(_ folder: String, worktreeOf parent: String? = nil) -> Workspace {
        Workspace(
            key: UUID(), folder: folder, configured: true, name: nil, pinnedName: nil,
            worktree: parent.map { LayoutDocument.Worktree(parentTitle: "a", parentFolder: $0, name: "one") },
            tabs: [tab(folder)])
    }

    @Test func aWorktreeMovedInItsBlockHereKeepsItsPlace_besideOneOpenedElsewhere() {
        let app = Self.configured("/app")
        let trees = ["one", "two", "three"].map { Self.configured("/app-\($0)", worktreeOf: "/app") }
        let (added, last) = (Self.configured("/app-new", worktreeOf: "/app"), Self.configured("/last"))

        let merged = Self.merged(
            base: [app] + trees + [last], mine: [app, trees[1], trees[2], trees[0], last],
            stored: [app] + trees + [added, last])

        #expect(merged.map(\.folder) == ["/app", "/app-two", "/app-three", "/app-one", "/app-new", "/last"])
    }

    @Test func aWorktreeOpenedElsewhereFollowsItsWorkspaceMovedHere() {
        let (app, other) = (Self.configured("/app"), Self.configured("/other"))
        let (one, two) = (
            Self.configured("/app-one", worktreeOf: "/app"), Self.configured("/app-two", worktreeOf: "/app")
        )
        let last = Self.configured("/last")

        let merged = Self.merged(
            base: [app, one, other, last], mine: [other, last, app, one], stored: [app, one, two, other, last])

        #expect(merged.map(\.folder) == ["/other", "/last", "/app", "/app-one", "/app-two"])
    }

    @Test func aClosedWorkspacesWorktreesMovedHereStayTogether_withOneOpenedElsewhere() {
        let trees = ["one", "two"].map { Self.configured("/app-\($0)", worktreeOf: "/app") }
        let added = Self.configured("/app-new", worktreeOf: "/app")
        let (other, last) = (Self.configured("/other"), Self.configured("/last"))

        let merged = Self.merged(
            base: trees + [other, last], mine: [other, last] + trees, stored: trees + [added, other, last])

        #expect(merged.map(\.folder) == ["/other", "/last", "/app-one", "/app-two", "/app-new"])
    }

    @Test func aWorkspaceBothChangedTakesEachNameFromTheSideThatChangedIt() {
        let mine = Self.renamed(a, name: "Mine", pinnedName: nil)
        let stored = Self.renamed(a, name: nil, pinnedName: "Theirs")

        let merged = Self.merged(base: [a], mine: [mine], stored: [stored])

        #expect(merged.map(\.name) == ["Mine"])
        #expect(merged.map(\.pinnedName) == ["Theirs"])
    }

    @Test func aWorkspaceBothChangedMergesItsTabs_soAChangeToEachTabLands() {
        let first = Self.tab("/a/1")
        let second = Self.tab("/a/2")
        let base = Self.workspace("/a", tabs: [first, second])
        var mine = base
        mine.tabs = [Self.split(first), second]
        var stored = base
        stored.tabs = [first, Self.split(second)]

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(merged.flatMap(\.tabs) == [Self.split(first), Self.split(second)])
    }

    @Test func aScrollKeepsItsStateAndAnotherWritersSplit() {
        var pageTab = Self.tab("/a")
        var page = LayoutDocument.Page(url: "https://example.com", token: 5, sessionState: Data([1]))
        pageTab.panes = .leaf(.init(cwd: "/a", page: page))
        let base = Self.workspace("/a", tabs: [pageTab])
        var mine = base
        page.sessionState = Data([2])
        mine.tabs[0].panes = .leaf(.init(cwd: "/a", page: page))
        var stored = base
        stored.tabs[0] = Self.split(pageTab)

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(merged.flatMap(\.tabs) == [Self.split(mine.tabs[0])])
        let remoteScroll = Self.merged(base: [base], mine: [stored], stored: [mine])
        #expect(remoteScroll.flatMap(\.tabs) == [Self.split(mine.tabs[0])])
    }

    @Test func pageHistoryStaysWithItsOwnersStore() {
        var pageTab = Self.tab("/a")
        let original = LayoutDocument.Page(url: "https://example.com", token: 5, sessionState: Data([1]))
        pageTab.panes = .leaf(.init(cwd: "/a", page: original))
        let base = Self.workspace("/a", tabs: [pageTab])
        var scrolled = base
        var revised = original
        revised.sessionState = Data([2])
        scrolled.tabs[0].panes = .leaf(.init(cwd: "/a", page: revised))
        var replaced = base
        let agentPage = LayoutDocument.Page(url: original.url, token: original.token, agentID: "server/t3")
        replaced.tabs[0].panes = .leaf(.init(cwd: "/a", page: agentPage))

        #expect(Self.merged(base: [base], mine: [replaced], stored: [scrolled]) == [replaced])
        let applied = LayoutDocument(workspaces: [replaced]).takingPageSessionStates(
            from: LayoutDocument(workspaces: [scrolled]))
        #expect(applied.workspaces == [replaced])
    }

    @Test func tabsFollowTheWorkspaceRules_forAnAdditionARemovalAndAMove() {
        let first = Self.tab("/a/1")
        let second = Self.tab("/a/2")
        let third = Self.tab("/a/3")
        let added = Self.tab("/a/added")
        let theirs = Self.tab("/a/theirs")
        let base = Self.workspace("/a", tabs: [first, second, third])
        var mine = base
        mine.tabs = [third, added, first]
        var stored = base
        stored.tabs = [first, second, third, theirs]

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(
            merged.flatMap(\.tabs).compactMap(\.panes.terminals.first?.cwd) == [
                "/a/3", "/a/added", "/a/1", "/a/theirs",
            ])
    }

    private static func leaf(_ address: String) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/a", terminal: address))
    }

    private static func beside(
        _ a: LayoutDocument.Pane, _ b: LayoutDocument.Pane, _ axis: LayoutDocument.Axis = .vertical
    ) -> LayoutDocument.Pane {
        .split(axis: axis, ratio: 0.5, a: a, b: b)
    }

    private static func float(_ address: String) -> LayoutDocument.Float {
        LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/a", terminal: address))
    }

    private static func changing(_ tab: Tab, _ change: (inout Tab) -> Void) -> Tab {
        var tab = tab
        change(&tab)
        return tab
    }

    private static func mergedTabs(base: [Tab], mine: [Tab], stored: [Tab]) -> [Tab] {
        let workspace = workspace("/a", tabs: base)
        let holding = { (tabs: [Tab]) in
            var held = workspace
            held.tabs = tabs
            return [held]
        }
        return merged(base: [workspace], mine: holding(mine), stored: holding(stored)).flatMap(\.tabs)
    }

    private static func served(_ panes: LayoutDocument.Pane) -> Tab {
        changing(tab("/a")) { $0.panes = panes }
    }

    @Test func independentDividersMergeButAConflictKeepsTheStoredRatio() {
        func tree(_ outer: Double, _ inner: Double) -> LayoutDocument.Pane {
            let nested = LayoutDocument.Pane.split(
                axis: .horizontal, ratio: inner, a: Self.leaf("t2"), b: Self.leaf("t3"))
            return .split(axis: .vertical, ratio: outer, a: Self.leaf("t1"), b: nested)
        }
        let base = Self.served(tree(0.5, 0.5))
        let mine = Self.changing(base) { $0.panes = tree(0.7, 0.4) }
        let stored = Self.changing(base) { $0.panes = tree(0.5, 0.6) }
        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])
        #expect(merged.first?.panes == tree(0.7, 0.6))
    }

    @Test func aResizeDoesNotFollowASwapOfUnservedPanesInTheSameFolder() {
        func pane(_ name: String) -> LayoutDocument.Pane {
            let record = LayoutDocument.Record(name: name, parent: nil, outlivesParent: false)
            return .leaf(LayoutDocument.Terminal(cwd: "/a", record: record))
        }
        let base = Self.served(Self.beside(pane("one"), pane("two")))
        let mine = Self.changing(base) {
            $0.panes = .split(axis: .vertical, ratio: 0.7, a: pane("one"), b: pane("two"))
        }
        let stored = Self.changing(base) { $0.panes = Self.beside(pane("two"), pane("one")) }
        #expect(Self.mergedTabs(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    @Test func aResizeDoesNotFollowASwapOrAxisChange() {
        let first = Self.leaf("t1")
        let second = Self.leaf("t2")
        let base = Self.served(Self.beside(first, second))
        let mine = Self.changing(base) { $0.panes = .split(axis: .vertical, ratio: 0.7, a: first, b: second) }
        for panes in [Self.beside(second, first), Self.beside(first, second, .horizontal)] {
            let stored = Self.changing(base) { $0.panes = panes }
            #expect(Self.mergedTabs(base: [base], mine: [mine], stored: [stored]) == [stored])
        }
    }

    @Test func aTabBothChangedTakesEachSidesChange() {
        let base = Self.served(Self.leaf("t1"))
        let drawer = LayoutDocument.Terminal(cwd: "/a", terminal: "t3")
        let mine = Self.changing(base) {
            $0.name = "Mine"
            $0.drawers.bottom = drawer
            $0.floats = [Self.float("t4")]
        }
        let stored = Self.changing(base) {
            $0.panes = Self.beside(Self.leaf("t1"), Self.leaf("t2"))
            $0.floats = [Self.float("t5")]
        }

        let expected = Self.changing(stored) {
            $0.name = "Mine"
            $0.drawers.bottom = drawer
            $0.floats = [Self.float("t5"), Self.float("t4")]
        }
        #expect(Self.mergedTabs(base: [base], mine: [mine], stored: [stored]) == [expected])
    }

    @Test func aTreeBothChangedKeepsEachSidesSplit_besideThePaneItSplit() {
        let base = Self.served(Self.beside(Self.leaf("t1"), Self.leaf("t2")))
        let mine = Self.changing(base) {
            $0.panes = Self.beside(Self.beside(Self.leaf("t3"), Self.leaf("t1"), .horizontal), Self.leaf("t2"))
        }
        let stored = Self.changing(base) {
            $0.panes = Self.beside(Self.leaf("t1"), Self.beside(Self.leaf("t2"), Self.leaf("t4"), .horizontal))
        }

        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])

        #expect(
            merged.map(\.panes) == [
                Self.beside(
                    Self.beside(Self.leaf("t3"), Self.leaf("t1"), .horizontal),
                    Self.beside(Self.leaf("t2"), Self.leaf("t4"), .horizontal))
            ])
    }

    @Test func severalPanesAddedHereKeepTheirArrangement() {
        let base = Self.served(Self.leaf("t1"))
        let added = Self.beside(Self.leaf("t3"), Self.leaf("t4"), .horizontal)
        let mine = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t1"), added) }
        let stored = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t2"), Self.leaf("t1")) }

        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])

        #expect(merged.map(\.panes) == [Self.beside(Self.leaf("t2"), Self.beside(Self.leaf("t1"), added))])
    }

    @Test func aPaneClosedOnEitherSideGoes_andThePanesAddedStay() {
        let base = Self.served(Self.beside(Self.leaf("t1"), Self.leaf("t2")))
        let closed = Self.changing(base) { $0.panes = Self.leaf("t2") }
        let split = Self.changing(base) {
            $0.panes = Self.beside(Self.beside(Self.leaf("t1"), Self.leaf("t3")), Self.leaf("t2"))
        }

        let expected = [Set(["t2", "t3"])]
        for (mine, stored) in [(closed, split), (split, closed)] {
            let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])
            #expect(merged.map { Set($0.terminals.compactMap(\.terminal)) } == expected)
        }
    }

    @Test func aPageAddedElsewhereStaysWhenAFloatIsAddedHere() {
        let base = Self.served(Self.leaf("t1"))
        let page = LayoutDocument.Pane.leaf(.init(cwd: "/a", page: .init(url: "https://example.com", token: 5)))
        let mine = Self.changing(base) { $0.floats = [Self.float("t2")] }
        let stored = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t1"), page) }

        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])

        #expect(merged == [Self.changing(stored) { $0.floats = [Self.float("t2")] }])
    }

    @Test func aTerminalBothSidesPlacedIsHeldOnce_inTheTreeOverAFloat() {
        let base = Self.served(Self.leaf("t1"))
        let floating = Self.changing(base) { $0.floats = [Self.float("t2")] }
        let split = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t1"), Self.leaf("t2")) }

        #expect(Self.mergedTabs(base: [base], mine: [floating], stored: [split]) == [split])
        #expect(Self.mergedTabs(base: [base], mine: [split], stored: [floating]) == [split])
        #expect(Self.mergedTabs(base: [base], mine: [floating], stored: [floating]) == [floating])
    }

    @Test func aPaneWhoseAddressArrivedHereIsHeldOnce() {
        let base = Self.tab("/a")
        let mine = Self.changing(base) { $0.panes = Self.leaf("t1") }
        let stored = Self.changing(base) {
            $0.panes = Self.beside(base.panes, Self.leaf("t2"))
        }

        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])

        #expect(merged.map { Set($0.terminals.map(\.terminal)) } == [["t1", "t2"]])
        #expect(merged.map(\.terminals.count) == [2])
    }

    @Test func theMainPaneStaysTheSamePane_whenAnotherSideSplitsBeforeIt() {
        let base = Self.changing(Self.served(Self.beside(Self.leaf("t1"), Self.leaf("t2")))) {
            $0.recipe = LayoutDocument.Recipe(tab: 0, mainPane: 1)
        }
        let mine = Self.changing(base) {
            $0.panes = Self.beside(Self.leaf("t1"), Self.beside(Self.leaf("t2"), Self.leaf("t3")))
        }
        let stored = Self.changing(base) {
            $0.panes = Self.beside(Self.beside(Self.leaf("t4"), Self.leaf("t1")), Self.leaf("t2"))
            $0.recipe = LayoutDocument.Recipe(tab: 0, mainPane: 2)
        }

        let merged = Self.mergedTabs(base: [base], mine: [mine], stored: [stored])

        #expect(merged.map(\.recipe) == [LayoutDocument.Recipe(tab: 0, mainPane: 2)])
        #expect(merged.map { $0.panes.terminals[2].terminal } == ["t2"])
    }

    @Test func aTabWhosePanesTheTwoSidesClosedBetweenThemGoes() {
        let base = Self.served(Self.beside(Self.leaf("t1"), Self.leaf("t2")))
        let kept = Self.tab("/kept")
        let mine = Self.changing(base) { $0.panes = Self.leaf("t1") }
        let stored = Self.changing(base) { $0.panes = Self.leaf("t2") }

        #expect(Self.mergedTabs(base: [base, kept], mine: [mine, kept], stored: [stored, kept]) == [kept])
    }

    @Test func aTabClosedOnOneSideGoes_whenTheOtherAddedNoPane() {
        let base = Self.served(Self.leaf("t1"))
        let kept = Self.tab("/kept")
        let changed = Self.changing(base) {
            $0.name = "Renamed"
            $0.floats = [Self.float("t2")]
        }

        #expect(Self.mergedTabs(base: [base, kept], mine: [kept], stored: [changed, kept]) == [kept])
        #expect(Self.mergedTabs(base: [base, kept], mine: [changed, kept], stored: [kept]) == [kept])
    }

    @Test func aTabClosedOnOneSideKeepsOnlyThePanesTheOtherAdded() {
        let base = Self.served(Self.leaf("t1"))
        let kept = Self.tab("/kept")
        let split = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t1"), Self.leaf("t2")) }
        let left = Self.changing(base) { $0.panes = Self.leaf("t2") }

        #expect(Self.mergedTabs(base: [base, kept], mine: [kept], stored: [split, kept]) == [left, kept])
        #expect(Self.mergedTabs(base: [base, kept], mine: [split, kept], stored: [kept]) == [left, kept])
    }

    @Test func aPaneAddedToAClosedTabIsHeldOnce_whenTheOtherSideShowsItElsewhere() {
        let base = Self.served(Self.leaf("t1"))
        let split = Self.changing(base) { $0.panes = Self.beside(Self.leaf("t1"), Self.leaf("t2")) }
        let reopened = Self.served(Self.leaf("t2"))

        #expect(Self.mergedTabs(base: [base], mine: [reopened], stored: [split]) == [reopened])
    }

    @Test func aTabBothSidesAddedKeepsTheOtherSidesSplit() {
        let mine = Self.served(Self.leaf("t1"))
        let stored = Self.changing(mine) { $0.panes = Self.beside(Self.leaf("t1"), Self.leaf("t2")) }

        #expect(Self.mergedTabs(base: [], mine: [mine], stored: [stored]) == [stored])
    }

    @Test func aWorkspaceClosedHereKeepsATabAddedElsewhere() {
        let added = Self.tab("/b/new")
        var stored = b
        stored.tabs.append(added)

        let merged = Self.merged(base: [a, b], mine: [a], stored: [a, stored])

        #expect(merged.map(\.key) == [a.key, b.key])
        #expect(merged.last?.tabs == [added])
    }

    @Test func aWorkspaceWhoseTabsTheTwoSidesRemovedBetweenThemGoes_soTheMergeStaysReadable() throws {
        let first = Self.tab("/b/1")
        let second = Self.tab("/b/2")
        let base = Self.workspace("/b", tabs: [first, second])
        var mine = base
        mine.tabs = [second]
        var stored = base
        stored.tabs = [first]

        let merged = LayoutMerge.merged(
            base: LayoutDocument(workspaces: [a, base]), mine: LayoutDocument(workspaces: [a, mine]),
            stored: LayoutDocument(workspaces: [a, stored]))

        #expect(merged.workspaces == [a])
        #expect(try LayoutDocument.decode(merged.encoded()) == merged)
    }
}
