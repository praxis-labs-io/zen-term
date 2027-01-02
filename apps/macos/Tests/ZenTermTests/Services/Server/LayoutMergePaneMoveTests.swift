import Foundation
import LayoutKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutMergePaneMoveTests {
    typealias Workspace = LayoutDocument.Workspace
    typealias Tab = LayoutDocument.Tab
    typealias Pane = LayoutDocument.Pane

    private static func leaf(_ address: String) -> Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/a", terminal: address))
    }

    private static func row(_ addresses: String...) -> Pane {
        addresses.dropFirst().reduce(leaf(addresses[0])) { .split(axis: .vertical, ratio: 0.5, a: $0, b: leaf($1)) }
    }

    private static func float(_ address: String) -> LayoutDocument.Float {
        LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/a", terminal: address))
    }

    private static func tab(_ panes: Pane, floats: [LayoutDocument.Float] = []) -> Tab {
        Tab(key: UUID(), name: nil, panes: panes, drawers: LayoutDocument.Drawers(), floats: floats, recipe: nil)
    }

    private static func showing(_ tab: Tab, _ panes: Pane, floats: [LayoutDocument.Float] = []) -> Tab {
        var tab = tab
        tab.panes = panes
        tab.floats = floats
        return tab
    }

    private static func workspace(_ folder: String, _ tabs: [Tab]) -> Workspace {
        Workspace(
            key: UUID(), folder: folder, configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: tabs)
    }

    private static func holding(_ workspace: Workspace, _ tabs: [Tab]) -> Workspace {
        var workspace = workspace
        workspace.tabs = tabs
        return workspace
    }

    private static func merged(base: [Workspace], mine: [Workspace], stored: [Workspace]) -> [Workspace] {
        LayoutMerge.merged(
            base: LayoutDocument(workspaces: base), mine: LayoutDocument(workspaces: mine),
            stored: LayoutDocument(workspaces: stored)
        ).workspaces
    }

    private static func tiled(in workspaces: [Workspace]) -> Set<String> {
        Set(workspaces.flatMap(\.tabs).flatMap(\.panes.terminals).compactMap(\.terminal))
    }

    private static func places(of address: String, in workspaces: [Workspace]) -> [UUID] {
        workspaces.flatMap(\.tabs).flatMap { tab in
            (tab.panes.terminals + tab.floats.map(\.pane)).filter { $0.terminal == address }.map { _ in tab.key }
        }
    }

    private let source = tab(row("t1", "t2"))
    private let target = tab(leaf("t3"))
    private let other = tab(leaf("t5"))

    @Test func aPaneMovedToAnotherTabOnOneSideIsHeldOnce_whileTheOtherSideSplitsBothTabs() {
        let base = Self.workspace("/a", [source, target])
        let moved = Self.holding(
            base, [Self.showing(source, Self.leaf("t1")), Self.showing(target, Self.row("t3", "t2"))])
        let split = Self.holding(
            base, [Self.showing(source, Self.row("t1", "t2", "t4")), Self.showing(target, Self.row("t3", "t6"))])

        for (mine, stored) in [(moved, split), (split, moved)] {
            let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

            #expect(Self.places(of: "t2", in: merged) == [target.key])
            #expect(Self.tiled(in: merged) == ["t1", "t2", "t3", "t4", "t6"])
        }
    }

    @Test func aPaneMovedToAnotherWorkspaceIsHeldOnce_andTheTabItEmptiedGoes() {
        let lone = Self.tab(Self.leaf("t7"))
        let from = Self.workspace("/a", [source, lone])
        let to = Self.workspace("/b", [target])
        let mine = [Self.holding(from, [source]), Self.holding(to, [Self.showing(target, Self.row("t3", "t7"))])]

        let merged = Self.merged(base: [from, to], mine: mine, stored: [from, to])

        #expect(merged == mine)
        #expect(Self.places(of: "t7", in: merged) == [target.key])
    }

    @Test func aPaneTwoSidesMovedToDifferentTabsStaysWhereTheStoredCopyHasIt() {
        let base = Self.workspace("/a", [source, target, other])
        let left = Self.showing(source, Self.leaf("t1"))
        let mine = Self.holding(base, [left, Self.showing(target, Self.row("t3", "t2")), other])
        let stored = Self.holding(base, [left, target, Self.showing(other, Self.row("t5", "t2"))])

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(Self.places(of: "t2", in: merged) == [other.key])
        #expect(merged == [stored])
    }

    @Test func anAgentFloatTwoSidesMovedWithItsPaneStaysWhereTheStoredCopyHasIt() {
        let agent = Self.showing(source, Self.row("t1", "t2"), floats: [Self.float("t9")])
        let base = Self.workspace("/a", [agent, target, other])
        let left = Self.showing(source, Self.leaf("t1"))
        let mine = Self.holding(
            base, [left, Self.showing(target, Self.row("t3", "t2"), floats: [Self.float("t9")]), other])
        let stored = Self.holding(
            base, [left, target, Self.showing(other, Self.row("t5", "t2"), floats: [Self.float("t9")])])

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(Self.places(of: "t9", in: merged) == [other.key])
        #expect(merged == [stored])
    }

    @Test func aTabLeftWithNoPaneByTheStoredCopysMoveGoes() {
        let base = Self.workspace("/a", [source, other])
        let left = Self.showing(source, Self.leaf("t1"))
        let mine = Self.holding(base, [left, other, Self.tab(Self.leaf("t2"))])
        let stored = Self.holding(base, [left, Self.showing(other, Self.row("t5", "t2"))])

        #expect(Self.merged(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    @Test func aWorkspaceWhoseLastTabIsLeftWithNoPaneGoes() {
        let from = Self.workspace("/a", [source, other])
        let to = Self.workspace("/b", [target])
        let left = Self.showing(source, Self.leaf("t1"))
        let mine = [Self.holding(from, [left, other]), Self.holding(to, [Self.showing(target, Self.leaf("t2"))])]
        let stored = [Self.holding(from, [left, Self.showing(other, Self.row("t5", "t2"))]), to]

        let merged = Self.merged(base: [from, to], mine: mine, stored: stored)

        #expect(merged == [stored[0]])
    }

    @Test func theMainPaneStaysTheSamePane_whenAPaneBeforeItIsHeldElsewhere() {
        let recipe = { (index: Int) in LayoutDocument.Recipe(tab: 0, mainPane: index) }
        var main = Self.showing(target, Self.leaf("t3"))
        main.recipe = recipe(0)
        let base = Self.workspace("/a", [source, main, other])
        let left = Self.showing(source, Self.leaf("t1"))
        var arrived = Self.showing(main, Self.row("t2", "t3"))
        arrived.recipe = recipe(1)
        let mine = Self.holding(base, [left, arrived, other])
        let stored = Self.holding(base, [left, main, Self.showing(other, Self.row("t5", "t2"))])

        #expect(Self.merged(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    private static func page(_ url: String, token: Int) -> Pane {
        .leaf(LayoutDocument.Terminal(cwd: nil, page: LayoutDocument.Page(url: url, token: token)))
    }

    private static func pages(in workspaces: [Workspace]) -> [String] {
        workspaces.flatMap(\.tabs).flatMap(\.panes.terminals).compactMap(\.page?.url).sorted()
    }

    @Test func twoPagesOpenedOnTwoMacsUnderOneTokenBothStay() {
        let (first, second) = (Self.tab(Self.row("t1")), Self.tab(Self.row("t2")))
        let base = Self.workspace("/a", [first, second])
        let split = { (tab: Tab, url: String) in
            Self.showing(tab, .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: Self.page(url, token: 101)))
        }
        let mine = Self.holding(base, [split(first, "https://a.test"), second])
        let stored = Self.holding(base, [first, split(second, "https://b.test")])

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(Self.pages(in: merged) == ["https://a.test", "https://b.test"])
    }

    @Test func aPageTwoSidesMovedToDifferentTabsStaysWhereTheStoredCopyHasIt() {
        let with = { (tab: Tab) in
            Self.showing(
                tab, .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: Self.page("https://a.test", token: 101)))
        }
        let (home, here, there) = (Self.tab(Self.row("t1")), Self.tab(Self.row("t2")), Self.tab(Self.row("t3")))
        let base = Self.workspace("/a", [with(home), here, there])
        let mine = Self.holding(base, [home, with(here), there])
        let stored = Self.holding(base, [home, here, with(there)])

        #expect(Self.merged(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    private static func showing(_ tab: Tab, _ panes: Pane, bottom: String? = nil, right: String? = nil) -> Tab {
        var tab = showing(tab, panes, floats: [])
        tab.drawers.bottom = bottom.map { LayoutDocument.Terminal(cwd: "/a", terminal: $0) }
        tab.drawers.right = right.map { LayoutDocument.Terminal(cwd: "/a", terminal: $0) }
        return tab
    }

    private static func served(in tab: Tab?) -> [String] { tab?.terminals.compactMap(\.terminal).sorted() ?? [] }

    private static func merged(base: Tab, mine: Tab, stored: Tab) -> Tab? {
        let workspace = workspace("/a", [base])
        return merged(base: [workspace], mine: [holding(workspace, [mine])], stored: [holding(workspace, [stored])])
            .first?.tabs.first
    }

    @Test func aPaneMovedBetweenTheTreeAndADrawerIsHeldOnce_whileTheOtherSideSplits() {
        let tiled = Self.showing(source, Self.row("t1", "t2"), bottom: nil)
        let drawn = Self.showing(source, Self.leaf("t1"), bottom: "t2")

        for (base, moved, split) in [
            (tiled, drawn, Self.showing(source, Self.row("t1", "t2", "t4"), bottom: nil)),
            (drawn, tiled, Self.showing(source, Self.row("t1", "t4"), bottom: "t2")),
        ] {
            for (mine, stored) in [(moved, split), (split, moved)] {
                let merged = Self.merged(base: base, mine: mine, stored: stored)

                #expect(Self.served(in: merged) == ["t1", "t2", "t4"])
                #expect(merged?.drawers == moved.drawers)
            }
        }
    }

    @Test func aSwapWithADrawerSurvivesTheOtherSidesSplit() {
        let base = Self.showing(source, Self.row("t1", "t2"), bottom: "t9")
        let swapped = Self.showing(source, Self.row("t1", "t9"), bottom: "t2")
        let split = Self.showing(source, Self.row("t1", "t2", "t4"), bottom: "t9")

        for (mine, stored) in [(swapped, split), (split, swapped)] {
            let merged = Self.merged(base: base, mine: mine, stored: stored)

            #expect(Self.served(in: merged) == ["t1", "t2", "t4", "t9"])
            #expect(merged?.drawers.bottom?.terminal == "t2")
        }
    }

    @Test func twoSidesFillingOneDrawer_putTheStoredPaneInTheLayout() {
        let base = Self.showing(source, Self.row("t1", "t2", "t3"), bottom: nil)
        let mine = Self.showing(source, Self.row("t1", "t3"), bottom: "t2")
        let stored = Self.showing(source, Self.row("t1", "t2"), bottom: "t3")

        let moved = Self.merged(base: base, mine: mine, stored: stored)
        let opened = Self.merged(
            base: base, mine: Self.showing(source, base.panes, bottom: "t8"),
            stored: Self.showing(source, base.panes, bottom: "t9"))

        #expect(moved?.drawers.bottom?.terminal == "t2")
        #expect(moved?.panes == Self.row("t1", "t3"))
        #expect(opened?.drawers.bottom?.terminal == "t8")
        #expect(opened?.panes == Self.row("t1", "t2", "t3", "t9"))
    }

    @Test func aDrawersPaneOneSideClosedStaysClosed_whileTheOtherReplacesIt() {
        let base = Self.showing(source, Self.row("t1", "t2"), bottom: "t9")
        let replaced = Self.showing(source, Self.row("t1", "t2"), bottom: "t8")

        #expect(Self.merged(base: base, mine: replaced, stored: base) == replaced)
        #expect(Self.merged(base: base, mine: base, stored: replaced) == replaced)
    }

    @Test func aPaneMovedToADrawerKeepsItsTab_whenTheOtherSideClosesTheRest() {
        let base = Self.showing(source, Self.row("t1", "t2"), bottom: nil)
        let moved = Self.showing(source, Self.leaf("t1"), bottom: "t2")
        let closed = Self.showing(source, Self.leaf("t2"), bottom: nil)
        let home = Self.showing(source, Self.leaf("t2"), bottom: nil)

        #expect(Self.merged(base: base, mine: moved, stored: closed) == home)
        #expect(Self.merged(base: base, mine: closed, stored: moved) == home)
    }

    @Test func aPaneTwoSidesMovedToTwoTabsDrawersStaysWhereTheStoredCopyHasIt() {
        let base = Self.workspace("/a", [source, target, other])
        let left = Self.showing(source, Self.leaf("t1"), bottom: nil)
        let mine = Self.holding(base, [left, Self.showing(target, target.panes, bottom: "t2"), other])
        let stored = Self.holding(base, [left, target, Self.showing(other, other.panes, right: "t2")])

        #expect(Self.merged(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    @Test func aPaneOneSideClosedStaysClosed_whenTheOtherMovedItBetweenTheTreeAndADrawer() {
        let tiled = Self.showing(source, Self.row("t1", "t2"), bottom: nil)
        let drawn = Self.showing(source, Self.leaf("t1"), bottom: "t2")
        let closed = Self.showing(source, Self.row("t1", "t4"), bottom: nil)

        for (base, moved) in [(tiled, drawn), (drawn, tiled)] {
            #expect(Self.merged(base: base, mine: closed, stored: moved) == closed)
            #expect(Self.merged(base: base, mine: moved, stored: closed) == closed)
        }
    }

    @Test func aTabOneSideClosedStaysClosed_whenTheOtherMovedItsDrawersPaneIntoTheTree() {
        let drawn = Self.showing(source, Self.leaf("t1"), bottom: "t2")
        let base = Self.workspace("/a", [drawn, other])
        let closed = Self.holding(base, [other])
        let moved = Self.holding(base, [Self.showing(source, Self.row("t1", "t2"), bottom: nil), other])

        #expect(Self.merged(base: [base], mine: [closed], stored: [moved]) == [closed])
        #expect(Self.merged(base: [base], mine: [moved], stored: [closed]) == [closed])
    }

    private static func scratching(_ tab: Tab, _ panes: Pane, _ address: String?, bottom: String? = nil) -> Tab {
        var tab = showing(tab, panes, bottom: bottom)
        tab.scratch = address.map { LayoutDocument.Terminal(cwd: "/a", terminal: $0) }
        return tab
    }

    @Test func aPaneMovedBetweenTheTreeAndScratchIsHeldOnce_whileTheOtherSideSplits() {
        let tiled = Self.scratching(source, Self.row("t1", "t2"), nil)
        let held = Self.scratching(source, Self.leaf("t1"), "t2")

        for (base, moved, split) in [
            (tiled, held, Self.scratching(source, Self.row("t1", "t2", "t4"), nil)),
            (held, tiled, Self.scratching(source, Self.row("t1", "t4"), "t2")),
        ] {
            for (mine, stored) in [(moved, split), (split, moved)] {
                let merged = Self.merged(base: base, mine: mine, stored: stored)

                #expect(Self.served(in: merged) == ["t1", "t2", "t4"])
                #expect(merged?.scratch == moved.scratch)
            }
        }
    }

    @Test func twoSidesFillingAnEmptyScratch_putTheStoredPaneInTheLayout() {
        let base = Self.scratching(source, Self.row("t1", "t2"), nil)

        let merged = Self.merged(
            base: base, mine: Self.scratching(source, base.panes, "t8"),
            stored: Self.scratching(source, base.panes, "t9"))

        #expect(merged?.scratch?.terminal == "t8")
        #expect(merged?.panes == Self.row("t1", "t2", "t9"))
    }

    @Test func scratchEndedOnOneSideStaysEnded() {
        let base = Self.scratching(source, Self.row("t1", "t2"), "t9")
        let ended = Self.scratching(source, base.panes, nil)
        let split = Self.scratching(source, Self.row("t1", "t2", "t4"), "t9")

        for (mine, stored) in [(ended, split), (split, ended)] {
            #expect(Self.served(in: Self.merged(base: base, mine: mine, stored: stored)) == ["t1", "t2", "t4"])
        }
    }

    @Test func aPaneMovedOutOfScratchStays_whenAnOlderAppDroppedScratchFromTheStoredCopy() {
        let base = Self.scratching(source, Self.row("t1", "t2"), "t9")
        let dropped = Self.scratching(source, base.panes, nil)
        let tiled = Self.scratching(source, Self.row("t1", "t2", "t9"), nil)
        let drawn = Self.scratching(source, base.panes, nil, bottom: "t9")

        #expect(Self.merged(base: base, mine: tiled, stored: dropped) == tiled)
        #expect(Self.merged(base: base, mine: drawn, stored: dropped) == drawn)
    }

    @Test func aPaneMovedIntoScratchKeepsTheTab_whenTheOtherSideClosedTheRest() {
        let base = Self.scratching(source, Self.row("t1", "t2"), nil)
        let mine = Self.scratching(source, Self.leaf("t1"), "t2")
        let stored = Self.scratching(source, Self.leaf("t2"), nil)

        let merged = Self.merged(base: base, mine: mine, stored: stored)

        #expect(merged?.panes == Self.leaf("t2"))
        #expect(merged?.scratch == nil)
    }

    @Test func aPaneTwoSidesMovedToTwoTabsLeavesScratchWhereTheStoredCopyLacksIt() {
        let base = Self.workspace("/a", [Self.scratching(source, Self.leaf("t1"), "t2"), target, other])
        let left = Self.scratching(source, Self.leaf("t1"), nil)
        let mine = Self.holding(base, [left, Self.scratching(target, Self.leaf("t3"), "t2"), other])
        let stored = Self.holding(base, [left, target, Self.showing(other, Self.row("t5", "t2"))])

        #expect(Self.merged(base: [base], mine: [mine], stored: [stored]) == [stored])
    }

    @Test func aHandbackFromAReopenedTabKeepsAFloatAddedToIt_inEitherWriteOrder() {
        let reopened = Self.tab(Self.leaf("t1"))
        let orig = Self.tab(Self.row("t0", "t1"))
        let base = Self.workspace("/a", [reopened])
        let addedFloat = Self.holding(base, [Self.showing(reopened, Self.leaf("t1"), floats: [Self.float("t2")])])
        let handedBack = Self.holding(base, [orig])

        for (mine, stored) in [(addedFloat, handedBack), (handedBack, addedFloat)] {
            let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

            #expect(Self.places(of: "t1", in: merged) == [orig.key])
            #expect(Self.tiled(in: merged) == ["t0", "t1", "t2"])
        }
    }

    @Test func aConcurrentReopenWithAFloatAndALateSaveKeepBothPanesAndHoldTheTerminalOnce() {
        let reopened = Self.tab(Self.leaf("t1"), floats: [Self.float("t2")])
        let orig = Self.tab(Self.row("t0", "t1"))
        let base = Self.workspace("/a", [])
        let mine = Self.holding(base, [reopened])
        let stored = Self.holding(base, [orig])

        let merged = Self.merged(base: [base], mine: [mine], stored: [stored])

        #expect(Self.places(of: "t1", in: merged) == [orig.key])
        #expect(Self.tiled(in: merged) == ["t0", "t1", "t2"])
    }
}
