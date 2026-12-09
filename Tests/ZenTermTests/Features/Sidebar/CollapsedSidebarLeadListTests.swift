import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct CollapsedSidebarLeadListTests {
    private static func row(_ name: String, nested: Bool = false, current: Bool = false, detail: String? = nil)
        -> SidebarRowItem
    {
        SidebarRowItem(
            id: .ghost(name), variant: nested ? .nested(.workspaceWorktree) : .leading(.workspace), name: name,
            detail: detail, number: nil, isActive: current, makesWorktrees: false)
    }

    private struct Opened {
        let lead = CollapsedSidebarLead()
        var list = PickerList()

        init(_ rows: [SidebarRowItem]) {
            lead.setItems(rows: rows, hosts: [])
            list.open(lead.listCatalog())
        }

        mutating func type(_ text: String) { _ = list.type(text, in: lead.listCatalog()) }

        var titles: [String] { list.visible.map { list.catalog.titles[$0] } }
        var highlightedTitle: String? { list.pick.map { list.catalog.titles[$0] } }
    }

    @Test func aQuery_landsTheHighlightOnTheFirstMatchThatIsNotCurrent() {
        var opened = Opened([Self.row("alpha", current: true), Self.row("alpine"), Self.row("beta")])
        #expect(opened.highlightedTitle == "alpha", "the list opens on the current workspace")

        opened.type("alp")

        #expect(opened.highlightedTitle == "alpine")
    }

    @Test func aQueryMatchingOnlyAWorktree_landsOnTheWorktree_notItsParent() {
        var opened = Opened([
            Self.row("alpha", current: true), Self.row("zen-term"), Self.row("polish-pass", nested: true),
        ])

        opened.type("polish")

        #expect(opened.titles == ["zen-term", "polish-pass"], "the worktree keeps its workspace above it")
        #expect(opened.highlightedTitle == "polish-pass")
    }

    @Test func aLongerQuery_movesTheHighlightOffAParentThatStoppedMatching() {
        var opened = Opened([Self.row("alpha", current: true), Self.row("beta"), Self.row("beta-fix", nested: true)])
        opened.type("beta")
        #expect(opened.highlightedTitle == "beta")

        opened.type("beta-fix")

        #expect(opened.titles == ["beta", "beta-fix"], "the parent stays listed above its worktree")
        #expect(opened.highlightedTitle == "beta-fix")
    }

    @Test func rowsChangingUnderAnOpenList_keepTheHighlightOnItsRow() {
        let rows = [Self.row("alpha", current: true), Self.row("beta"), Self.row("gamma")]
        var opened = Opened(rows)
        _ = opened.list.move(1)
        _ = opened.list.move(1)
        #expect(opened.highlightedTitle == "gamma")

        opened.lead.setItems(rows: [rows[0], Self.row("beta", detail: "main"), rows[2]], hosts: [])
        opened.list.reload(opened.lead.listCatalog(), keeping: 2)

        #expect(opened.highlightedTitle == "gamma")
    }

    @Test func noMatch_listsNothing_andSaysSo() {
        var opened = Opened([Self.row("alpha", current: true)])

        opened.type("zzz")

        #expect(opened.titles.isEmpty)
        #expect(opened.lead.noMatchesText() == "No open workspace matches")
    }
}
