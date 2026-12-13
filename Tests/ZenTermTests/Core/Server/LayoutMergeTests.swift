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

    @Test func aTabBothChangedTakesThisMacsVersionWhole() {
        let base = Self.tab("/a/1")
        var mine = Self.split(base)
        mine.drawers.bottom = LayoutDocument.Terminal(cwd: "/drawer")
        var stored = base
        stored.floats = [LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/float"))]
        let workspace = Self.workspace("/a", tabs: [base])
        var mineWorkspace = workspace
        mineWorkspace.tabs = [mine]
        var storedWorkspace = workspace
        storedWorkspace.tabs = [stored]

        let merged = Self.merged(base: [workspace], mine: [mineWorkspace], stored: [storedWorkspace])

        #expect(merged.flatMap(\.tabs) == [mine])
    }

    @Test(arguments: [true, false])
    func concurrentWaitingFloatsJoinAnExistingReopenedTab(removalIsLocal: Bool) {
        let tab = Self.tab("/a", key: LayoutRestore.Orphan.reopenedKey(of: UUID()))
        var base = Self.workspace("/a", tabs: [tab])
        let leaving = LayoutDocument.Float(pane: .init(cwd: "/a", terminal: "t1"))
        let local = LayoutDocument.Float(pane: .init(cwd: "/a", terminal: "t2"))
        let remote = LayoutDocument.Float(pane: .init(cwd: "/a", terminal: "t3"))
        base.tabs[0].floats = [leaving]
        var mine = base
        mine.tabs[0].floats = removalIsLocal ? [local] : [leaving, local]
        var stored = base
        stored.tabs[0].floats = removalIsLocal ? [leaving, remote] : [remote]

        let tabs = Self.merged(base: [base], mine: [mine], stored: [stored]).flatMap(\.tabs)

        #expect(tabs.map { Set($0.floats.compactMap(\.pane.terminal)) } == [Set(["t2", "t3"])])
    }

    @Test func aConcurrentFloatDoesNotReplaceThePanePromotedDuringHandoff() throws {
        let original = UUID()
        let returned = LayoutDocument.Terminal(cwd: "/a", terminal: "t1")
        let promoted = LayoutDocument.Terminal(cwd: "/a", terminal: "t2")
        let added = LayoutDocument.Terminal(cwd: "/a", terminal: "t3")
        var reopened = Self.tab("/a", key: LayoutRestore.Orphan.reopenedKey(of: original))
        reopened.panes = .leaf(returned)
        let base = Self.workspace("/a", tabs: [reopened])
        var late = Self.tab("/a", key: original)
        late.panes = .leaf(returned)
        var first = base
        first.tabs[0].floats = [.init(pane: promoted)]
        first.tabs.append(late)
        let stored = Self.merged(base: [base], mine: [first], stored: [base])
        var mine = base
        mine.tabs[0].floats = [.init(pane: added)]

        let tabs = Self.merged(base: [base], mine: [mine], stored: stored).flatMap(\.tabs)
        let remaining = try #require(tabs.first { $0.key == reopened.key })

        #expect(remaining.panes == .leaf(promoted))
        #expect(remaining.floats == [.init(pane: added)])
    }

    @Test func aRemovalElsewhereBeatsAChangeHere() {
        let tab = Self.tab("/b/1")
        let kept = Self.tab("/b/2")
        let base = Self.workspace("/b", tabs: [tab, kept])
        var mine = base
        mine.tabs = [Self.split(tab), kept]
        var stored = base
        stored.tabs = [kept]

        #expect(
            Self.merged(
                base: [a, base], mine: [Self.renamed(a, name: "Mine", pinnedName: nil), mine], stored: [stored]) == [
                    stored
                ])
    }

    @Test func aRemovalHereBeatsAChangeElsewhere() {
        let tab = Self.tab("/b/1")
        let kept = Self.tab("/b/2")
        let base = Self.workspace("/b", tabs: [tab, kept])
        var mine = base
        mine.tabs = [kept]
        var stored = base
        stored.tabs = [Self.split(tab), kept]

        let merged = Self.merged(
            base: [a, base], mine: [mine], stored: [Self.renamed(a, name: "Theirs", pinnedName: nil), stored])

        #expect(merged == [mine])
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

    @Test func aReopenedTab_givesATerminalBackToTheTabItStoodInFor_andKeepsItsOtherPanes() {
        func leaf(_ address: String) -> LayoutDocument.Pane {
            .leaf(LayoutDocument.Terminal(cwd: "/", terminal: address))
        }
        var late = Self.tab("/late")
        late.floats = [LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/", terminal: "t9"))]
        var reopened = Self.tab("/", key: LayoutRestore.Orphan.reopenedKey(of: late.key))
        reopened.panes = .split(axis: .vertical, ratio: 0.5, a: leaf("t9"), b: leaf("t10"))
        var alone = Self.tab("/", key: LayoutRestore.Orphan.reopenedKey(of: UUID()))
        alone.panes = leaf("t9")
        let workspace = Self.workspace("/a")
        var mine = workspace
        mine.tabs.append(late)
        var stored = workspace
        stored.tabs += [reopened, alone]

        let merged = Self.merged(base: [workspace], mine: [mine], stored: [stored])

        let tabs = merged.first?.tabs ?? []
        #expect(tabs.first { $0.key == late.key }?.terminals.compactMap(\.terminal) == ["t9"])
        #expect(tabs.first { $0.key == reopened.key }?.panes == leaf("t10"), "the reopened tab kept the terminal")
        #expect(tabs.first { $0.key == alone.key }?.panes == leaf("t9"), "a tab reopened for another tab lost a pane")
    }

    @Test(arguments: [true, false])
    func aReopenedTabThatReturnsItsTree_promotesADrawerOrFloatToKeepTheTab(hasDrawer: Bool) throws {
        let returned = LayoutDocument.Terminal(cwd: "/", terminal: "t9")
        let drawer = LayoutDocument.Terminal(cwd: "/drawer", terminal: "t10")
        let float = LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/float", terminal: "t11"))
        var late = Self.tab("/late")
        late.floats = [LayoutDocument.Float(pane: returned)]
        var reopened = Self.tab("/", key: LayoutRestore.Orphan.reopenedKey(of: late.key))
        reopened.panes = .leaf(returned)
        reopened.drawers.right = hasDrawer ? drawer : nil
        reopened.floats = [float]
        var mine = a
        mine.tabs.append(late)
        var stored = a
        stored.tabs.append(reopened)

        let tabs = Self.merged(base: [a], mine: [mine], stored: [stored]).flatMap(\.tabs)

        let kept = try #require(tabs.first { $0.key == reopened.key })
        #expect(kept.panes == .leaf(hasDrawer ? drawer : float.pane))
        #expect(kept.drawers.right == nil)
        #expect(kept.floats == (hasDrawer ? [float] : []))
        #expect(tabs.flatMap(\.terminals).filter { $0.terminal == "t9" } == [returned])
    }
}
