import Foundation
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LayoutClosePlanTests {
    private let workspaceA = WorkspaceID(raw: 1)
    private let workspaceB = WorkspaceID(raw: 2)

    @Test func goneTabsRemoveTheActiveTabLast_andEmptyWorkspacesClose() {
        let (wsKey, k1, k2, k3) = (UUID(), UUID(), UUID(), UUID())
        let open = [
            LayoutClosePlan.Workspace(
                id: workspaceA, key: wsKey,
                tabs: [.init(id: TabID(1), key: k1), .init(id: TabID(2), key: k2), .init(id: TabID(3), key: k3)],
                activeTab: TabID(2))
        ]

        let plan = LayoutClosePlan(
            open: open, listed: [:], showingWorkspace: workspaceA, shownTab: TabID(2), movedTabs: [])

        #expect(
            plan.workspaces == [
                .init(
                    workspace: workspaceA, removeTabs: [TabID(1), TabID(3), TabID(2)], closesWorkspace: true,
                    tabOrder: [])
            ])
        #expect(!plan.showsActiveTab)
    }

    @Test func aWorkspaceWhoseLastTabMovedOutCloses_andDoesNotRepaintItsTab() {
        let (sourceKey, targetKey, keptKey) = (UUID(), UUID(), UUID())
        let open = [
            LayoutClosePlan.Workspace(id: workspaceA, key: sourceKey, tabs: [], activeTab: nil),
            LayoutClosePlan.Workspace(
                id: workspaceB, key: targetKey, tabs: [.init(id: TabID(1), key: keptKey)], activeTab: TabID(1)),
        ]

        let plan = LayoutClosePlan(
            open: open, listed: [targetKey: [keptKey]], showingWorkspace: workspaceA, shownTab: TabID(1),
            movedTabs: [TabID(1)])

        #expect(plan.workspaces[0].closesWorkspace)
        #expect(!plan.workspaces[1].closesWorkspace)
        #expect(!plan.showsActiveTab)
    }

    @Test func aWorkspaceThatLosesTheShowingTabButKeepsOrGainsOneStaysOpenAndRepaints() {
        let (sourceKey, nextKey, addedKey) = (UUID(), UUID(), UUID())
        let open = [
            LayoutClosePlan.Workspace(
                id: workspaceA, key: sourceKey,
                tabs: [.init(id: TabID(1), key: nextKey), .init(id: TabID(3), key: addedKey)],
                activeTab: TabID(1))
        ]

        let plan = LayoutClosePlan(
            open: open, listed: [sourceKey: [addedKey, nextKey]], showingWorkspace: workspaceA, shownTab: TabID(2),
            movedTabs: [TabID(2)])

        #expect(
            plan.workspaces == [
                .init(workspace: workspaceA, removeTabs: [], closesWorkspace: false, tabOrder: [addedKey, nextKey])
            ])
        #expect(plan.showsActiveTab)
    }

    @Test func anUnmovedShowingTabDoesNotRepaint_andAnUnlistedTabLeaves() {
        let (sourceKey, keptKey, goneKey) = (UUID(), UUID(), UUID())
        let open = [
            LayoutClosePlan.Workspace(
                id: workspaceA, key: sourceKey,
                tabs: [.init(id: TabID(1), key: keptKey), .init(id: TabID(2), key: goneKey)],
                activeTab: TabID(1))
        ]

        let plan = LayoutClosePlan(
            open: open, listed: [sourceKey: [keptKey]], showingWorkspace: workspaceA, shownTab: TabID(1),
            movedTabs: [])

        #expect(
            plan.workspaces == [
                .init(workspace: workspaceA, removeTabs: [TabID(2)], closesWorkspace: false, tabOrder: [keptKey])
            ])
        #expect(!plan.showsActiveTab)
    }
}
