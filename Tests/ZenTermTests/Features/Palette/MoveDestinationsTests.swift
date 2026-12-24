import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MoveDestinationsTests {
    private typealias Destinations = MoveDestinations

    private func tab(_ raw: Int, _ title: String, takesPane: Bool = true) -> Destinations.Tab {
        Destinations.Tab(id: TabID(raw), title: title, takesPane: takesPane)
    }

    private var workspaces: [Destinations.Workspace] {
        [
            Destinations.Workspace(
                id: WorkspaceID(raw: 1), name: "api", machine: nil, tabs: [tab(1, "server"), tab(2, "logs")]),
            Destinations.Workspace(id: WorkspaceID(raw: 2), name: "web", machine: nil, tabs: [tab(3, "vite")]),
            Destinations.Workspace(id: WorkspaceID(raw: 3), name: "far", machine: "mini", tabs: [tab(4, "build")]),
        ]
    }

    private func source(
        drawer: DrawerEdge? = nil, takesNewTabHere: Bool = true, occupants: [DrawerEdge: String] = [:],
        scratch: String? = nil, floatAgent: String? = nil
    ) -> Destinations.Source {
        Destinations.Source(
            tab: TabID(1), workspace: WorkspaceID(raw: 1), drawer: drawer, takesNewTabHere: takesNewTabHere,
            occupants: occupants, scratchOccupant: scratch, floatAgent: floatAgent)
    }

    private func listed(_ sections: [Destinations.Section]) -> [String] {
        sections.flatMap { section in
            ["# \(section.title)"]
                + section.rows.map { $0.detail.isEmpty ? $0.title : "\($0.title) | \($0.detail)" }
        }
    }

    @Test func aPane_listsItsDrawers_newTabs_andOtherTabsOnItsMachineOnly() {
        let sections = Destinations.forPane(source(), in: workspaces, recent: [])

        #expect(
            listed(sections) == [
                "# This Tab", "Bottom Drawer", "Right Drawer", "Scratch",
                "# New", "New Tab", "New Tab in web",
                "# Tabs", "logs | api", "vite | web",
            ])
        #expect(
            sections.flatMap(\.rows).map(\.target) == [
                .pane(.drawer(.bottom, of: TabID(1))), .pane(.drawer(.right, of: TabID(1))),
                .pane(.scratch(of: TabID(1))),
                .pane(.newTab(in: nil)), .pane(.newTab(in: WorkspaceID(raw: 2))),
                .pane(.tab(TabID(2))), .pane(.tab(TabID(3))),
            ])
    }

    @Test func anOccupiedDrawer_namesWhatItSwapsWith() {
        let sections = Destinations.forPane(source(occupants: [.right: "lazygit"]), in: workspaces, recent: [])

        #expect(Array(listed(sections)[1...2]) == ["Bottom Drawer", "Right Drawer | Swaps With lazygit"])
    }

    @Test func anOccupiedScratch_namesWhatItSwapsWith_andTakesATabsOnlyPane() {
        let sections = Destinations.forPane(
            source(takesNewTabHere: false, scratch: "claude"), in: workspaces, recent: [])

        #expect(
            Array(listed(sections).prefix(5)) == [
                "# This Tab", "Bottom Drawer", "Right Drawer", "Scratch | Swaps With claude", "# New",
            ])
        #expect(sections[0].rows.last?.target == .pane(.scratch(of: TabID(1))))
    }

    @Test func aPaneWithAParentAgent_listsItsFloatLast_andIsFoundByTheAgentsName() {
        let sections = Destinations.forPane(source(floatAgent: "claude"), in: workspaces, recent: [])

        #expect(
            Array(listed(sections).prefix(5)) == [
                "# This Tab", "Bottom Drawer", "Right Drawer", "Scratch", "Float | Of claude",
            ])
        #expect(sections[0].rows.last?.target == .pane(.float(over: nil)))
        #expect(listed(Destinations.matching("claude", in: sections)) == ["# This Tab", "Float | Of claude"])
    }

    @Test func aTabsOnlyPane_hasNoNewTabThere_butTakesAnyDrawerAndScratch() {
        let sections = Destinations.forPane(
            source(takesNewTabHere: false, occupants: [.bottom: "htop"]), in: workspaces, recent: [])

        #expect(
            listed(sections) == [
                "# This Tab", "Bottom Drawer | Swaps With htop", "Right Drawer", "Scratch",
                "# New", "New Tab in web",
                "# Tabs", "logs | api", "vite | web",
            ])
    }

    @Test func aDrawersPane_leavesItsOwnDrawerOut_andCanReturnToTheLayout() {
        let sections = Destinations.forPane(
            source(drawer: .bottom, occupants: [.bottom: "htop"]), in: workspaces, recent: [])

        #expect(
            Array(listed(sections).prefix(6)) == [
                "# This Tab", "Tab Layout", "Right Drawer", "Scratch", "# New", "New Tab",
            ])
        #expect(sections[0].rows[0].target == .pane(.tab(TabID(1))))
    }

    @Test func aDrawersPane_hasNoTabLayoutRow_whenTheLayoutHasNoRoom() {
        var crowded = source(drawer: .bottom, occupants: [.bottom: "htop"])
        crowded.layoutTakesPane = false

        let sections = Destinations.forPane(crowded, in: workspaces, recent: [])

        #expect(Array(listed(sections).prefix(2)) == ["# This Tab", "Right Drawer"])
    }

    @Test func tabsListMostRecentFirst_thenTheRestInWorkspaceOrder() {
        let sections = Destinations.forPane(source(), in: workspaces, recent: [TabID(1), TabID(3)])

        #expect(sections.last?.rows.map(\.title) == ["vite", "logs"])
    }

    @Test func aTabThatWouldRefuseThePane_isLeftOut() {
        var all = workspaces
        all[0].tabs[1].takesPane = false

        let sections = Destinations.forPane(source(), in: all, recent: [])

        #expect(sections.last?.rows.map(\.title) == ["vite"])
    }

    @Test func aTab_listsTheOtherWorkspacesOnItsMachine() {
        let sections = Destinations.forTab(in: WorkspaceID(raw: 1), among: workspaces)

        #expect(listed(sections) == ["# Workspaces", "web"])
        #expect(sections.first?.rows.map(\.target) == [.workspace(WorkspaceID(raw: 2))])
        #expect(Destinations.forTab(in: WorkspaceID(raw: 3), among: workspaces) == [])
    }

    @Test func typingMatchesTabTitlesAndWorkspaceNames_andDropsEmptySections() {
        let sections = Destinations.forPane(source(), in: workspaces, recent: [])

        #expect(
            listed(Destinations.matching("web", in: sections)) == [
                "# New", "New Tab in web", "# Tabs", "vite | web",
            ])
        #expect(listed(Destinations.matching("logs", in: sections)) == ["# Tabs", "logs | api"])
        #expect(listed(Destinations.matching("api logs", in: sections)) == ["# Tabs", "logs | api"])
        #expect(Destinations.matching("zzzz", in: sections) == [])
    }

    @Test func recentTabsRecordsNewestFirst_ignoresNilAndRepeats_andPromotesRevisitedTabs() {
        var recent = MovePickers.RecentTabs()
        recent.noteShown(nil)
        #expect(recent.tabs.isEmpty)

        recent.noteShown(TabID(1))
        recent.noteShown(TabID(2))
        recent.noteShown(TabID(2))
        recent.noteShown(TabID(3))
        recent.noteShown(TabID(1))
        #expect(recent.tabs == [TabID(1), TabID(3), TabID(2)])

        let sections = Destinations.forPane(source(), in: workspaces, recent: recent.tabs)
        #expect(sections.last?.rows.map(\.title) == ["vite", "logs"])
    }
}
