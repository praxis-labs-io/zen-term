import Foundation
import LayoutKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutRelocationTests {
    typealias Workspace = LayoutDocument.Workspace
    typealias Tab = LayoutDocument.Tab
    typealias Terminal = LayoutDocument.Terminal

    private static func page(_ token: Int, agentID: String? = nil) -> Terminal {
        Terminal(cwd: nil, page: LayoutDocument.Page(url: "about:blank", token: token, agentID: agentID))
    }

    private static func tab(_ panes: [Terminal], floats: [String] = [], key: UUID = UUID()) -> Tab {
        Tab(
            key: key, name: nil,
            panes: panes.dropFirst().reduce(.leaf(panes[0])) {
                .split(axis: .vertical, ratio: 0.5, a: $0, b: .leaf($1))
            }, drawers: LayoutDocument.Drawers(),
            floats: floats.map { LayoutDocument.Float(pane: Terminal(cwd: nil, terminal: $0)) })
    }

    private static func tab(_ panes: String..., floats: [String] = [], key: UUID = UUID()) -> Tab {
        tab(panes.map { Terminal(cwd: nil, terminal: $0) }, floats: floats, key: key)
    }

    private static func workspace(_ tabs: Tab..., key: UUID = UUID()) -> Workspace {
        Workspace(
            key: key, folder: "/tmp", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: tabs)
    }

    private static func place(_ workspace: Workspace, _ tab: Tab) -> LayoutRelocation.Place {
        LayoutRelocation.Place(workspace, tab)
    }

    @Test func aPaneListedInAnotherTabMoves_andOneItsOwnTabStillListsStays() {
        let (a, b) = (Self.tab("t1", "t2"), Self.tab("t3"))
        let open = Self.workspace(a, b)

        let moved = LayoutRelocation(
            from: [[open]],
            to: [Self.workspace(Self.tab("t1", key: a.key), Self.tab("t3", "t2", key: b.key), key: open.key)],
            opening: 0)
        let doubled = LayoutRelocation(
            from: [[open]],
            to: [Self.workspace(Self.tab("t1", "t2", key: a.key), Self.tab("t3", "t2", key: b.key), key: open.key)],
            opening: 0)

        #expect(moved.tabs.isEmpty)
        #expect(moved.panes == [.init(pane: .terminal("t2"), from: Self.place(open, a), crossesWindows: false)])
        #expect(doubled.panes.isEmpty)
    }

    @Test func aTabListedInAnotherWorkspaceMovesWithItsPanes_andOneAMergeLeftInBothStays() {
        let (a, b) = (Self.tab("t1", floats: ["t2"]), Self.tab("t3"))
        let (from, to) = (Self.workspace(a), Self.workspace(b))

        let moved = LayoutRelocation(from: [[from, to]], to: [Self.workspace(b, a, key: to.key)], opening: 0)
        let doubled = LayoutRelocation(from: [[from, to]], to: [from, Self.workspace(b, a, key: to.key)], opening: 0)

        #expect(moved.tabs == [.init(tab: Self.place(from, a), to: to.key, crossesWindows: false)])
        #expect(moved.panes.isEmpty)
        #expect(doubled.tabs.isEmpty)
        #expect(doubled.panes.isEmpty)
    }

    @Test func aPaneLeavingATabThatAlsoMoves_movesFromWhereItIsOpen() {
        let (a, b) = (Self.tab("t1", "t2"), Self.tab("t3"))
        let (from, to) = (Self.workspace(a), Self.workspace(b))

        let moved = LayoutRelocation(
            from: [[from, to]],
            to: [Self.workspace(Self.tab("t3", "t2", key: b.key), Self.tab("t1", key: a.key), key: to.key)],
            opening: 0)

        #expect(moved.tabs.map(\.tab) == [Self.place(from, a)])
        #expect(moved.panes == [.init(pane: .terminal("t2"), from: Self.place(from, a), crossesWindows: false)])
    }

    @Test func aMoveCrossesWindows_whenAnotherWindowHoldsTheTarget_orOpensIt() {
        let (a, b, c) = (Self.tab("t1", "t2"), Self.tab("t3"), Self.tab("t4"))
        let (first, second) = (Self.workspace(a, c), Self.workspace(b))
        let opened = UUID()
        let layouts = [
            Self.workspace(Self.tab("t1", key: a.key), key: first.key),
            Self.workspace(Self.tab("t3", "t2", key: b.key), key: second.key), Self.workspace(c, key: opened),
        ]

        let elsewhere = LayoutRelocation(from: [[first], [second]], to: layouts, opening: 1)
        let here = LayoutRelocation(from: [[first], [second]], to: layouts, opening: 0)

        #expect(elsewhere.panes.map(\.crossesWindows) == [true])
        #expect(elsewhere.tabs == [.init(tab: Self.place(first, c), to: opened, crossesWindows: true)])
        #expect(here.tabs.map(\.crossesWindows) == [false])
    }

    @Test func aFloatItsOwnTabsTreeListsMoves_evenWhenItsFloatsStillListIt() {
        let a = Self.tab("t1", floats: ["t2"])
        let open = Self.workspace(a)
        let docked = Self.tab("t1", "t2", floats: ["t2"], key: a.key)

        let moved = LayoutRelocation(from: [[open]], to: [Self.workspace(docked, key: open.key)], opening: 0)

        #expect(moved.panes.map(\.pane) == [.terminal("t2")])
    }

    @Test func aFloatItsOwnTabsTreeListsMoves_evenWhenADrawerListsItToo() {
        let a = Self.tab("t1", floats: ["t2"])
        let open = Self.workspace(a)
        var docked = Self.tab("t1", "t2", key: a.key)
        docked.drawers.bottom = Terminal(cwd: nil, terminal: "t2")

        let moved = LayoutRelocation(from: [[open]], to: [Self.workspace(docked, key: open.key)], opening: 0)

        #expect(moved.panes.map(\.pane) == [.terminal("t2")])
    }

    @Test func aPageMovesByItsTokenAndAgent_andNeverWhenTheDocumentListsItsTokenTwice() {
        let shell = Terminal(cwd: nil, terminal: "t1")
        let (a, b) = (Self.tab([shell, Self.page(7, agentID: "x")]), Self.tab("t3"))
        let open = Self.workspace(a, b)
        func moved(to pages: Terminal...) -> [LayoutRelocation.Pane] {
            let target = Self.tab([Terminal(cwd: nil, terminal: "t3")] + pages, key: b.key)
            return LayoutRelocation(
                from: [[open]], to: [Self.workspace(Self.tab("t1", key: a.key), target, key: open.key)], opening: 0
            ).panes.map(\.pane)
        }

        #expect(moved(to: Self.page(7, agentID: "x")) == [.page(7, agentID: "x")])
        #expect(moved(to: Self.page(7, agentID: "y")).isEmpty)
        #expect(moved(to: Self.page(7, agentID: "x"), Self.page(7)).isEmpty)
    }

    private static func drawn(_ tree: String, bottom: String? = nil, right: String? = nil, key: UUID) -> Tab {
        var tab = tab(tree, key: key)
        tab.drawers.bottom = bottom.map { Terminal(cwd: nil, terminal: $0) }
        tab.drawers.right = right.map { Terminal(cwd: nil, terminal: $0) }
        return tab
    }

    @Test func aPaneMovesBetweenTheTreeAndADrawer_andOneStillInItsDrawerStays() {
        let key = UUID()
        let open = Self.workspace(Self.drawn("t1", bottom: "t2", right: "t3", key: key))
        func moved(to tab: Tab) -> [LayoutRelocation.Pane] {
            LayoutRelocation(from: [[open]], to: [Self.workspace(tab, key: open.key)], opening: 0).panes.map(\.pane)
        }

        #expect(moved(to: Self.drawn("t1", bottom: "t2", right: "t3", key: key)).isEmpty)
        #expect(moved(to: Self.drawn("t2", bottom: "t1", right: "t3", key: key)) == [.terminal("t1"), .terminal("t2")])
        #expect(moved(to: Self.drawn("t1", bottom: "t3", right: "t2", key: key)) == [.terminal("t2"), .terminal("t3")])
        #expect(moved(to: Self.drawn("t1", bottom: "t2", key: key)).isEmpty)
    }

    @Test func aPaneMovesBetweenScratchAndTheTreeOrADrawer_andOneStillInScratchStays() {
        let key = UUID()
        func holding(_ tree: String, bottom: String? = nil, scratch: String?) -> Tab {
            var tab = Self.drawn(tree, bottom: bottom, key: key)
            tab.scratch = scratch.map { Terminal(cwd: nil, terminal: $0) }
            return tab
        }
        let open = Self.workspace(holding("t1", bottom: "t2", scratch: "t3"))
        func moved(to tab: Tab) -> [LayoutRelocation.Pane] {
            LayoutRelocation(from: [[open]], to: [Self.workspace(tab, key: open.key)], opening: 0).panes.map(\.pane)
        }

        #expect(moved(to: holding("t1", bottom: "t2", scratch: "t3")).isEmpty)
        #expect(moved(to: holding("t3", bottom: "t2", scratch: "t1")) == [.terminal("t1"), .terminal("t3")])
        #expect(moved(to: holding("t1", bottom: "t3", scratch: "t2")) == [.terminal("t2"), .terminal("t3")])
        #expect(moved(to: holding("t1", bottom: "t2", scratch: nil)).isEmpty)
    }

    @Test func aDrawersPaneAnotherTabListsMovesFromTheTabThatHasItOpen() {
        let (a, b) = (Self.drawn("t1", bottom: "t2", key: UUID()), Self.tab("t3"))
        let open = Self.workspace(a, b)

        let moved = LayoutRelocation(
            from: [[open]],
            to: [Self.workspace(Self.tab("t1", key: a.key), Self.drawn("t3", right: "t2", key: b.key), key: open.key)],
            opening: 0)

        #expect(moved.panes == [.init(pane: .terminal("t2"), from: Self.place(open, a), crossesWindows: false)])
    }

    @Test func aTerminalATreeAndADrawerBothList_movesOnce() {
        let (a, b) = (Self.tab("t1", "t2"), Self.tab("t3"))
        let open = Self.workspace(a, b)
        var target = Self.tab("t3", "t2", key: b.key)
        target.drawers.bottom = Terminal(cwd: nil, terminal: "t2")

        let moved = LayoutRelocation(
            from: [[open]], to: [Self.workspace(Self.tab("t1", key: a.key), target, key: open.key)], opening: 0)

        #expect(moved.panes.map(\.pane) == [.terminal("t2")])
    }

    @Test func aTabMoveDoesNotDependOnWorkspaceListingOrder() {
        let (a, b) = (Self.tab("t1"), Self.tab("t2"))
        let (from, to) = (Self.workspace(a), Self.workspace(b))
        let movedTargetFirst = LayoutRelocation(
            from: [[from, to]],
            to: [Self.workspace(b, a, key: to.key), Self.workspace(Self.tab("t3"), key: from.key)], opening: 0)
        let movedSourceFirst = LayoutRelocation(
            from: [[from, to]],
            to: [Self.workspace(Self.tab("t3"), key: from.key), Self.workspace(b, a, key: to.key)], opening: 0)

        #expect(movedTargetFirst.tabs == [.init(tab: Self.place(from, a), to: to.key, crossesWindows: false)])
        #expect(movedSourceFirst.tabs == movedTargetFirst.tabs)
    }

    @Test func aPaneListedInTabsOfTwoWindowsStaysInItsOwnWindow_andAPaneToAnUnopenedTabMovesLocally() {
        let (a, b) = (Self.tab("t1", "t2"), Self.tab("t3"))
        let (first, second) = (Self.workspace(Self.tab("t0")), Self.workspace(a, b))
        let duplicatedAcrossWindows = LayoutRelocation(
            from: [[first], [second]],
            to: [
                Self.workspace(Self.tab("t1", key: a.key), Self.tab("t3", "t2", key: b.key), key: second.key),
                Self.workspace(Self.tab("t0", "t2", key: first.tabs[0].key), key: first.key),
            ],
            opening: 0)
        #expect(
            duplicatedAcrossWindows.panes == [
                .init(pane: .terminal("t2"), from: Self.place(second, a), crossesWindows: false)
            ])
        let duplicatedWhileHomeKeepsIt = LayoutRelocation(
            from: [[first], [second]],
            to: [
                Self.workspace(Self.tab("t0", "t2", key: first.tabs[0].key), key: first.key),
                second,
            ],
            opening: 0)
        #expect(duplicatedWhileHomeKeepsIt.panes.isEmpty)

        let added = Self.tab("t2")
        let toNewTab = LayoutRelocation(
            from: [[second]],
            to: [Self.workspace(Self.tab("t1", key: a.key), added, key: second.key)], opening: 0)
        #expect(toNewTab.panes == [.init(pane: .terminal("t2"), from: Self.place(second, a), crossesWindows: false)])
    }
}
