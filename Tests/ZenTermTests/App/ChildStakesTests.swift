import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ChildStakesTests {
    private static func pane(
        window: Int = 1, tab: Int = 1, token: Int, location: PaneHandle.Location = .tree,
        parent: Int? = nil, outlivesParent: Bool = false, isBusy: Bool = false, isVisible: Bool = true,
        isPage: Bool = false, runsAgent: Bool = false
    ) -> FamilyStakes.Pane {
        FamilyStakes.Pane(
            window: window, tab: TabID(tab), token: token, location: location,
            record: PaneRecord(parent: parent, outlivesParent: outlivesParent),
            isBusy: isBusy, isVisible: isVisible, isPage: isPage, runsAgent: runsAgent)
    }

    @Test func splitPageChildIsCountedAsCascaded() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [2])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func drawerPageChildIsCountedEvenWhenParentIsOnlyTreePane() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .drawer(.right), parent: 1),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [2])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func unrelatedIdleDrawerInClosingTabIsNotCascaded() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .drawer(.bottom)),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens.isEmpty)
    }

    @Test func otherTabIdleTerminalCascadesAndClosesItsTab() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2), TabID(3)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 2, token: 2, parent: 1),
                Self.pane(tab: 3, token: 3),
            ],
            closingTabs: [FamilyStakes.Tab(window: 1, tab: TabID(1))], closingPanes: [])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [2])
        #expect(stakes.cascadedTabs == [FamilyStakes.Tab(window: 1, tab: TabID(2))])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func nestedGrandchildrenCascadeThroughVisibleAndHiddenParents() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isVisible: false),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4, parent: 3),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [3, 4])
    }

    @Test func grandchildDrawerInClosingTabIsStillCascadedRegardlessOfPaneOrder() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 4, location: .drawer(.right), parent: 3),
                Self.pane(tab: 2, token: 3, parent: 2),
                Self.pane(tab: 2, token: 2, parent: 1),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [4, 3, 2])
    }

    @Test func outlivesParentStopsCascadeForChildAndGrandchild() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, outlivesParent: true),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens.isEmpty)
    }

    @Test func outlivesParentExcludesDrawerAndOtherTabPageChildrenFromCascade() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2), TabID(3)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2),
                Self.pane(tab: 1, token: 3, location: .drawer(.right), parent: 1, outlivesParent: true),
                Self.pane(tab: 2, token: 4, parent: 1, outlivesParent: true),
                Self.pane(tab: 3, token: 5, parent: 1),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [5])
        #expect(stakes.cascadedTabs == [FamilyStakes.Tab(window: 1, tab: TabID(3))])
    }

    @Test func hiddenFloatRulesExcludeIdleAndIncludeBusyOrShown() {
        let hiddenIdle = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: false, isVisible: false),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(hiddenIdle.runningTokens.isEmpty)
        #expect(hiddenIdle.cascadedTokens.isEmpty)

        let hiddenBusy = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: true, isVisible: false),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(hiddenBusy.runningTokens == [2])
        #expect(hiddenBusy.cascadedTokens.isEmpty)

        let shownIdle = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .float, parent: 1, isBusy: false, isVisible: true),
                Self.pane(tab: 2, token: 3),
            ],
            closingTabs: [], closingPanes: [1])
        #expect(shownIdle.runningTokens.isEmpty)
        #expect(shownIdle.cascadedTokens == [2])
    }

    @Test func drawerParentCascadesToVisibleChildren() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, location: .drawer(.bottom)),
                Self.pane(tab: 1, token: 3, parent: 2),
                Self.pane(tab: 2, token: 4, parent: 2, isBusy: true),
                Self.pane(tab: 2, token: 5),
            ],
            closingTabs: [], closingPanes: [2])

        #expect(stakes.runningTokens == [4])
        #expect(stakes.cascadedTokens == [3])
        #expect(!stakes.closesOwnerWindow)
    }

    @Test func busyVisibleChildReportsOnlyInRunning() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, isBusy: true),
                Self.pane(tab: 1, token: 3, parent: 1, isBusy: false),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1])

        #expect(stakes.runningTokens == [2])
        #expect(stakes.cascadedTokens == [3])
    }

    @Test func closingWindowCascadesToChildInOtherWindow() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1)]), .init(id: 2, tabs: [TabID(1)])], owner: 1,
            panes: [
                Self.pane(window: 1, tab: 1, token: 1),
                Self.pane(window: 2, tab: 1, token: 2, parent: 1),
            ],
            closingTabs: [FamilyStakes.Tab(window: 1, tab: TabID(1))], closingPanes: [])

        #expect(stakes.runningTokens.isEmpty)
        #expect(stakes.cascadedTokens == [2])
        #expect(stakes.otherEmptiedWindows == [2])
    }

    @Test func sparingWorkOfExcludesSparedLineageFromRunning() {
        let stakes = FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
            panes: [
                Self.pane(tab: 1, token: 1),
                Self.pane(tab: 1, token: 2, parent: 1, isBusy: true),
                Self.pane(tab: 2, token: 3, parent: 2, isBusy: true),
                Self.pane(tab: 2, token: 4),
            ],
            closingTabs: [], closingPanes: [1], sparingWorkOf: 1)

        #expect(stakes.runningTokens.isEmpty)
    }

    private static func closing(
        _ closing: Set<Int>, floatParent: Int = 2, isBusy: Bool = true, isPage: Bool = false,
        dockedRunsAgent: Bool = false, agentAbove: Bool = false, sparingWorkOf spared: Int? = nil
    ) -> FamilyStakes {
        FamilyStakes.compute(
            windows: [.init(id: 1, tabs: [TabID(1), TabID(2)])], owner: 1,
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
        #expect(Self.closing([1], agentAbove: agentAbove).runningTokens == [3, 4])
        #expect(Self.closing([1], isBusy: false, agentAbove: agentAbove).cascadedTokens == [3])
    }

    @Test func aParentClosingItsChildStillCountsTheFloatUnderTheDockedShell() {
        #expect(Self.closing([1], sparingWorkOf: 1).runningTokens.contains(3))
    }

    @Test func closingTheDockedShellCountsItsFloat() {
        #expect(Self.closing([2]).runningTokens == [3, 4])
    }

    @Test func aFloatKeptByAnAgentBelowTheClosingPane_andAPageFloat_areNotCounted() {
        #expect(Self.closing([1], dockedRunsAgent: true).runningTokens.isEmpty)
        #expect(Self.closing([1], isPage: true).runningTokens.isEmpty)
        #expect(Self.closing([5]).runningTokens.isEmpty)
    }
}
