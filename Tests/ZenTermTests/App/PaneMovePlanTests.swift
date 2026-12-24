import PaneKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneMovePlanTests {
    private let workspaceA = WorkspaceID(raw: 1)
    private let workspaceB = WorkspaceID(raw: 2)
    private let tabA = TabID(10)
    private let tabB = TabID(20)

    private func window(
        workspaces: [WorkspaceID: PaneMovePlan.Workspace]? = nil,
        tabWorkspaces: [TabID: WorkspaceID]? = nil,
        occupied: Set<SinglePaneContainer> = [],
        arrivalRefusals: [TabID: PaneRearrangeRefusal] = [:],
        stakes: CloseStakes? = nil,
        shownScratch: TabID? = nil
    ) -> PaneMovePlan.Window {
        let allWorkspaces =
            workspaces
            ?? [
                workspaceA: PaneMovePlan.Workspace(id: workspaceA, machine: nil, offlineMachine: nil),
                workspaceB: PaneMovePlan.Workspace(id: workspaceB, machine: nil, offlineMachine: nil),
            ]
        let tabs = tabWorkspaces ?? [tabA: workspaceA, tabB: workspaceB]
        return PaneMovePlan.Window(
            workspaceHolding: { tabs[$0].flatMap { allWorkspaces[$0] } },
            workspace: { allWorkspaces[$0] },
            holdsPane: { occupied.contains($0) },
            arrivalRefusal: { tab, _ in arrivalRefusals[tab] },
            closeStakes: { _, _ in stakes },
            shownScratch: shownScratch)
    }

    @Test func aTiledPaneMovesToAnotherTabOrANewTab() throws {
        let pane = PaneMovePlan.Pane(token: 1, tab: tabA)

        let toTab = try PaneMovePlan.decide(
            moving: pane, to: .tab(tabB), at: .rootEdge(.left), following: true, in: window()
        ).get()
        #expect(toTab.place == .layout(tabB, .rootEdge(.left)))
        #expect(toTab.workspace == workspaceB)
        #expect(!toTab.startsShell)
        #expect(toTab.sourceTab == .stays)
        #expect(toTab.focus == .pane)
        #expect(toTab.changesLabels)

        let toNewTab = try PaneMovePlan.decide(
            moving: pane, to: .newTab(in: nil), at: .rootEnd, following: false, in: window()
        ).get()
        #expect(toNewTab.place == .newTab)
        #expect(toNewTab.workspace == workspaceA)
        #expect(toNewTab.focus == .stays)
        #expect(toNewTab.changesLabels)

        let toOtherWorkspace = try PaneMovePlan.decide(
            moving: pane, to: .newTab(in: workspaceB), at: .rootEnd, following: false, in: window()
        ).get()
        #expect(toOtherWorkspace.workspace == workspaceB)
    }

    @Test func onlyAFollowedTiledPaneEnteringAFloatOverItsShownTabUsesTransferMotion() throws {
        func decides(_ location: PaneHandle.Location, over tab: TabID, following: Bool) throws -> PaneMovePlan {
            try PaneMovePlan.decide(
                moving: .init(token: 1, tab: tabA, location: location),
                to: .float(over: tab), at: .rootEnd, following: following, in: window()
            ).get()
        }

        let visible = try decides(.tree, over: tabA, following: true)
        #expect(visible.showsTransferredFloat(in: tabA))
        #expect(!visible.showsTransferredFloat(in: tabB))
        #expect(!visible.showsTransferredFloat(in: nil))
        let staysHidden = try decides(.tree, over: tabA, following: false)
        let acrossTabs = try decides(.tree, over: tabB, following: true)
        let drawer = try decides(.drawer(.bottom), over: tabA, following: true)
        #expect(!staysHidden.showsTransferredFloat(in: tabA))
        #expect(!acrossTabs.showsTransferredFloat(in: tabB))
        #expect(!drawer.showsTransferredFloat(in: tabA))
    }

    @Test func onlyAuxiliaryTransfersInTheShowingTabUseAuxiliaryMotion() throws {
        func plan(
            _ from: PaneHandle.Location, _ to: PaneMove.Destination, shownScratch: TabID? = nil
        ) throws -> PaneMovePlan {
            try PaneMovePlan.decide(
                moving: .init(token: 1, tab: tabA, location: from), to: to, at: .rootEnd,
                following: false, in: window(shownScratch: shownScratch)
            ).get()
        }

        let drawers = try plan(.drawer(.right), .drawer(.bottom, of: tabA))
        let tiledToDrawer = try plan(.tree, .drawer(.bottom, of: tabA))
        let drawerToScratch = try plan(.drawer(.right), .scratch(of: tabA), shownScratch: tabA)
        let scratchToDrawer = try plan(.scratch, .drawer(.bottom, of: tabA), shownScratch: tabA)
        let scratchToLayout = try plan(.scratch, .tab(tabA))
        let acrossTabs = try plan(.drawer(.right), .scratch(of: tabB))
        let helper = try plan(.tree, .float(over: tabA))
        for sameTab in [drawers, tiledToDrawer, drawerToScratch, scratchToDrawer, scratchToLayout] {
            #expect(sameTab.transfersAuxiliaryPane(in: tabA))
            #expect(!sameTab.transfersAuxiliaryPane(in: tabB))
        }
        #expect(!drawers.touchesScratch)
        #expect(!tiledToDrawer.touchesScratch)
        #expect(drawerToScratch.touchesScratch && scratchToDrawer.touchesScratch && scratchToLayout.touchesScratch)
        #expect(!acrossTabs.transfersAuxiliaryPane(in: tabA))
        #expect(!acrossTabs.transfersAuxiliaryPane(in: tabB))
        #expect(!helper.transfersAuxiliaryPane(in: tabA))
    }

    @Test func aFloatSource_orMissingSourceOrTarget_isRefused() {
        let floatPane = PaneMovePlan.Pane(token: 1, tab: tabA, location: .float)
        #expect(
            PaneMovePlan.decide(moving: floatPane, to: .tab(tabB), at: .rootEnd, following: false, in: window())
                == .failure(.float))

        let missing = PaneMovePlan.Pane(token: 1, tab: TabID(99))
        #expect(
            PaneMovePlan.decide(moving: missing, to: .tab(tabB), at: .rootEnd, following: false, in: window())
                == .failure(.gone))

        let pane = PaneMovePlan.Pane(token: 1, tab: tabA)
        #expect(
            PaneMovePlan.decide(moving: pane, to: .tab(TabID(99)), at: .rootEnd, following: false, in: window())
                == .failure(.gone))
        #expect(
            PaneMovePlan.decide(
                moving: pane, to: .newTab(in: WorkspaceID(raw: 99)), at: .rootEnd, following: false, in: window())
                == .failure(.gone))
        #expect(
            PaneMovePlan.decide(moving: pane, to: .float(over: nil), at: .rootEnd, following: false, in: window())
                == .failure(.gone))
    }

    @Test func aMoveToWhereThePaneAlreadyIsRefuses() {
        let tiled = PaneMovePlan.Pane(token: 1, tab: tabA, location: .tree)
        #expect(
            PaneMovePlan.decide(moving: tiled, to: .tab(tabA), at: .rootEnd, following: false, in: window())
                == .failure(.sameTab))

        let drawer = PaneMovePlan.Pane(token: 1, tab: tabA, location: .drawer(.bottom))
        #expect(
            PaneMovePlan.decide(
                moving: drawer, to: .drawer(.bottom, of: nil), at: .rootEnd, following: false, in: window())
                == .failure(.sameDrawer))

        let scratch = PaneMovePlan.Pane(token: 1, tab: tabA, location: .scratch)
        #expect(
            PaneMovePlan.decide(moving: scratch, to: .scratch(of: nil), at: .rootEnd, following: false, in: window())
                == .failure(.sameScratch))
    }

    @Test func aMoveAcrossMachinesOrWhileOfflineIsRefused() {
        let pane = PaneMovePlan.Pane(token: 1, tab: tabA)
        let remote = window(workspaces: [
            workspaceA: PaneMovePlan.Workspace(id: workspaceA, machine: nil, offlineMachine: nil),
            workspaceB: PaneMovePlan.Workspace(id: workspaceB, machine: "air", offlineMachine: nil),
        ])
        #expect(
            PaneMovePlan.decide(moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: remote)
                == .failure(.otherMachine("air")))

        let offline = window(workspaces: [
            workspaceA: PaneMovePlan.Workspace(id: workspaceA, machine: "air", offlineMachine: "air"),
            workspaceB: PaneMovePlan.Workspace(id: workspaceB, machine: "air", offlineMachine: nil),
        ])
        #expect(
            PaneMovePlan.decide(moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: offline)
                == .failure(.offline("air")))
    }

    @Test func aTargetInFocusModeRefusesLayoutAndDrawer_andNoRoomRefusesLayoutOnly() throws {
        let pane = PaneMovePlan.Pane(token: 1, tab: tabA)
        let zoomed = window(arrivalRefusals: [tabB: .focusMode])
        #expect(
            PaneMovePlan.decide(moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: zoomed)
                == .failure(.focusMode))
        #expect(
            PaneMovePlan.decide(moving: pane, to: .drawer(.right, of: tabB), at: .rootEnd, following: false, in: zoomed)
                == .failure(.focusMode))
        #expect(
            try PaneMovePlan.decide(moving: pane, to: .scratch(of: tabB), at: .rootEnd, following: false, in: zoomed)
                .get().place == .container(SinglePaneContainer(tab: tabB, drawer: nil)))
        #expect(
            try PaneMovePlan.decide(moving: pane, to: .float(over: tabB), at: .rootEnd, following: false, in: zoomed)
                .get().place == .float(over: tabB))

        let tight = window(arrivalRefusals: [tabB: .tooSmall])
        #expect(
            PaneMovePlan.decide(moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: tight)
                == .failure(.noRoom))
        #expect(
            try PaneMovePlan.decide(
                moving: pane, to: .drawer(.right, of: tabB), at: .rootEnd, following: false, in: tight
            )
            .get().place == .container(SinglePaneContainer(tab: tabB, drawer: .right)))
    }

    @Test func movingATabsOnlyTiledPanePlansShellKeepCloseOrRefusal() throws {
        let pane = PaneMovePlan.Pane(token: 1, tab: tabA, isOnlyTiled: true, floats: [2])
        let idle = CloseStakes(closesWindow: false, closesOtherWindows: 0, isRunning: false, panes: [], floats: [])
        let busy = CloseStakes(closesWindow: false, closesOtherWindows: 0, isRunning: true, panes: [], floats: [])

        #expect(
            PaneMovePlan.decide(
                moving: pane, to: .newTab(in: nil), at: .rootEnd, following: false, in: window(stakes: idle))
                == .failure(.onlyPane))

        let closes = try PaneMovePlan.decide(
            moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: window(stakes: idle)
        ).get()
        #expect(closes.sourceTab == .closes)
        #expect(!closes.startsShell)

        let takesShell = try PaneMovePlan.decide(
            moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: window(stakes: busy)
        ).get()
        #expect(takesShell.sourceTab == .takesNewShell)

        let intoEmptyDrawer = try PaneMovePlan.decide(
            moving: pane, to: .drawer(.bottom, of: nil), at: .rootEnd, following: false, in: window(stakes: idle)
        ).get()
        #expect(intoEmptyDrawer.startsShell)
        #expect(intoEmptyDrawer.sourceTab == .stays)
        #expect(!intoEmptyDrawer.changesLabels)

        let container = SinglePaneContainer(tab: tabA, drawer: .bottom)
        let swapWithDrawer = try PaneMovePlan.decide(
            moving: pane, to: .drawer(.bottom, of: nil), at: .rootEnd, following: false,
            in: window(occupied: [container], stakes: idle)
        ).get()
        #expect(!swapWithDrawer.startsShell)
        #expect(swapWithDrawer.sourceTab == .stays)

        let intoSameTabFloat = try PaneMovePlan.decide(
            moving: pane, to: .float(over: tabA), at: .rootEnd, following: false, in: window(stakes: idle)
        ).get()
        #expect(intoSameTabFloat.sourceTab == .takesNewShell)
        #expect(!intoSameTabFloat.startsShell)
        #expect(!intoSameTabFloat.changesLabels)

        let intoOtherTabFloat = try PaneMovePlan.decide(
            moving: pane, to: .float(over: tabB), at: .rootEnd, following: false, in: window(stakes: idle)
        ).get()
        #expect(intoOtherTabFloat.sourceTab == .closes)
        #expect(intoOtherTabFloat.changesLabels)
    }

    @Test func aMovePassesThePaneAndItsFloatsToCloseStakes() throws {
        var leftOut: Set<Int> = []
        let pane = PaneMovePlan.Pane(token: 10, tab: tabA, isOnlyTiled: true, floats: [11, 12])
        let w = PaneMovePlan.Window(
            workspaceHolding: { _ in PaneMovePlan.Workspace(id: workspaceA, machine: nil, offlineMachine: nil) },
            workspace: { _ in PaneMovePlan.Workspace(id: workspaceA, machine: nil, offlineMachine: nil) },
            holdsPane: { _ in false },
            arrivalRefusal: { _, _ in nil },
            closeStakes: { _, leaving in
                leftOut = leaving
                return CloseStakes(closesWindow: false, closesOtherWindows: 0, isRunning: false, panes: [], floats: [])
            },
            shownScratch: nil)

        _ = try PaneMovePlan.decide(moving: pane, to: .tab(tabB), at: .rootEnd, following: false, in: w).get()

        #expect(leftOut == [10, 11, 12])
    }

    @Test func scratchLabelAndFocusRulesMatchContainerAndFollowing() throws {
        let tiled = PaneMovePlan.Pane(token: 1, tab: tabA)
        let toScratch = try PaneMovePlan.decide(
            moving: tiled, to: .scratch(of: nil), at: .rootEnd, following: false, in: window(shownScratch: tabA)
        ).get()
        #expect(toScratch.changesLabels)
        #expect(toScratch.focus == .scratch(of: tabA))

        let fromScratch = PaneMovePlan.Pane(token: 1, tab: tabA, location: .scratch)
        let backToLayout = try PaneMovePlan.decide(
            moving: fromScratch, to: .tab(tabA), at: .rootEnd, following: false, in: window(shownScratch: tabA)
        ).get()
        #expect(backToLayout.changesLabels)
        #expect(backToLayout.focus == .scratch(of: tabA))

        let followingToFloat = try PaneMovePlan.decide(
            moving: fromScratch, to: .float(over: tabA), at: .rootEnd, following: true, in: window(shownScratch: tabA)
        ).get()
        #expect(followingToFloat.changesLabels)
        #expect(followingToFloat.focus == .pane)

        let unrelatedScratch = try PaneMovePlan.decide(
            moving: tiled, to: .drawer(.bottom, of: nil), at: .rootEnd, following: false,
            in: window(shownScratch: tabB)
        ).get()
        #expect(unrelatedScratch.focus == .stays)
    }
}
