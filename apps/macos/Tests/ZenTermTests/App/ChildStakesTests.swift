import Testing
import ZenTermCore
import ZenTermTestSupport

@Suite(.leakChecked)
struct ChildStakesTests {
    private static func pane(
        window: Int64 = 1, tab: Int64 = 1, token: Int64, location: FamilyPlace = .tree,
        parent: Int64? = nil, outlivesParent: Bool = false, isBusy: Bool = false, isVisible: Bool = true,
        isPage: Bool = false, runsAgent: Bool = false
    ) -> FamilyPane {
        FamilyPane(
            id: token, window: window, tab: tab, place: location, parent: parent, outlivesParent: outlivesParent,
            isBusy: isBusy, isVisible: isVisible, isPage: isPage, runsAgent: runsAgent)
    }

    private static func stakes(
        windows: [FamilyWindow], owner: Int64, panes: [FamilyPane], closingTabs: [FamilyTab], closingPanes: [Int64],
        sparingWorkOf spared: Int64? = nil
    ) -> FamilyStakes {
        familyStakes(
            windows: windows, owner: owner, panes: panes, closingTabs: closingTabs, closingPanes: closingPanes,
            sparingWorkOf: spared)
    }

    @Test func splitPageChildIsCountedAsCascaded() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [2])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func drawerPageChildIsCountedEvenWhenParentIsOnlyTreePane() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .rightDrawer, parent: 1),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [2])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func unrelatedIdleDrawerInClosingTabIsNotCascaded() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .bottomDrawer),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded.isEmpty)
    }

    @Test func otherTabIdleTerminalCascadesAndClosesItsTab() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2, 3])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 2, token: 2, parent: 1),
                Self.pane(tab: 3, token: 3),
            ],
            closingTabs: [FamilyTab(window: 1, tab: 1)], closingPanes: [])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [2])
        #expect(stakes.cascadedTabs == [FamilyTab(window: 1, tab: 2)])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func nestedGrandchildrenCascadeThroughVisibleAndHiddenParents() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isVisible: false),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4, parent: 3),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [3, 4])
    }

    @Test func grandchildDrawerInClosingTabIsStillCascadedRegardlessOfPaneOrder() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 4, location: .rightDrawer, parent: 3),
                Self.pane(tab: 2, token: 3, parent: 2),
                Self.pane(tab: 2, token: 2, parent: 1),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [4, 3, 2])
    }

    @Test func outlivesParentStopsCascadeForChildAndGrandchild() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, outlivesParent: true),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded.isEmpty)
    }

    @Test func outlivesParentExcludesDrawerAndOtherTabPageChildrenFromCascade() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2, 3])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2),
                Self.pane(tab: 1, token: 3, location: .rightDrawer, parent: 1, outlivesParent: true),
                Self.pane(tab: 2, token: 4, parent: 1, outlivesParent: true),
                Self.pane(tab: 3, token: 5, parent: 1),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [5])
        #expect(stakes.cascadedTabs == [FamilyTab(window: 1, tab: 3)])
    }

    @Test func hiddenFloatRulesExcludeIdleAndIncludeBusyOrShown() {
        let hiddenIdle = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: false, isVisible: false),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(hiddenIdle.running.isEmpty)
        #expect(hiddenIdle.cascaded.isEmpty)

        let hiddenBusy = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: true, isVisible: false),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(hiddenBusy.running == [2])
        #expect(hiddenBusy.cascaded.isEmpty)

        let shownIdle = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: false, isVisible: true),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(shownIdle.running.isEmpty)
        #expect(shownIdle.cascaded == [2])
    }

    @Test func drawerParentCascadesToVisibleChildren() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .bottomDrawer),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4, parent: 2, isBusy: true),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [2])

        #expect(stakes.running == [4])
        #expect(stakes.cascaded == [3])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func busyVisibleChildReportsOnlyInRunning() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, isBusy: true),
                Self.pane(tab: 1, token: 3, parent: 1, isBusy: false),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.running == [2])
        #expect(stakes.cascaded == [3])
    }

    @Test func closingWindowCascadesToChildInOtherWindow() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1]), .init(id: 2, tabs: [1])], owner: 1,
            panes: [
                Self.pane(window: 1, tab: 1, token: 1),
                Self.pane(window: 2, tab: 1, token: 2, parent: 1),
            ],
            closingTabs: [FamilyTab(window: 1, tab: 1)], closingPanes: [])

        #expect(stakes.running.isEmpty)
        #expect(stakes.cascaded == [2])
        #expect(stakes.otherEmptiedWindows == [2])
    }

    @Test func sparingWorkOfExcludesSparedLineageFromRunning() {
        let stakes = Self.stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, isBusy: true),
                Self.pane(tab: 2, token: 3, parent: 2, isBusy: true),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1], sparingWorkOf: 1)

        #expect(stakes.running.isEmpty)
    }

    private static func closing(
        _ closing: [Int64], floatParent: Int64 = 2, isBusy: Bool = true, isPage: Bool = false,
        dockedRunsAgent: Bool = false, agentAbove: Bool = false, sparingWorkOf spared: Int64? = nil
    ) -> FamilyStakes {
        stakes(
            windows: [.init(id: 1, tabs: [1, 2])], owner: 1,
            panes: [
                pane(tab: 1, token: 9, runsAgent: agentAbove),
                pane(tab: 1, token: 1, parent: 9, runsAgent: true),
                pane(tab: 1, token: 2, parent: 1, outlivesParent: true, isBusy: true, runsAgent: dockedRunsAgent),
                pane(tab: 1, token: 3, location: .float, parent: floatParent, isBusy: isBusy, isPage: isPage),
                pane(tab: 2, token: 4, parent: 3, isBusy: true),
                pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: closing, sparingWorkOf: spared)
    }

    @Test(arguments: [false, true])
    func closingAnAgentCountsTheFloatUnderItsDockedShell_andNotTheShell(agentAbove: Bool) {
        #expect(Self.closing([1], agentAbove: agentAbove).running == [3, 4])
        #expect(Self.closing([1], isBusy: false, agentAbove: agentAbove).cascaded == [3])
    }

    @Test func aParentClosingItsChildStillCountsTheFloatUnderTheDockedShell() {
        #expect(Self.closing([1], sparingWorkOf: 1).running.contains(3))
    }

    @Test func closingTheDockedShellCountsItsFloat() {
        #expect(Self.closing([2]).running == [3, 4])
    }

    @Test func aFloatKeptByAnAgentBelowTheClosingPane_andAPageFloat_areNotCounted() {
        #expect(Self.closing([1], dockedRunsAgent: true).running.isEmpty)
        #expect(Self.closing([1], isPage: true).running.isEmpty)
        #expect(Self.closing([5]).running.isEmpty)
    }
}
