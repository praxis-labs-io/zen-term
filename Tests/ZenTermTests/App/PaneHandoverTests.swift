import AppKit
import PaneKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class PaneHandoverTests {
    private let tabAID = TabID(1)
    private let tabBID = TabID(2)
    private let newTabID = TabID(3)
    private let tabA = MountedTab(size: NSSize(width: 2000, height: 1000))
    private let tabB = MountedTab(size: NSSize(width: 2000, height: 1000))
    private var scratchSurfaces: [RecordingSurface] = []
    private var openedTabs: [TabController.Moved] = []
    private lazy var floats = ToolFloatController(
        presentOverlay: { _ in }, sessionCWD: { nil }, yieldFocus: {}, restoreFocus: {},
        currentTabID: { [weak self] in self?.tabAID },
        makeSurface: { [weak self] in
            let surface = RecordingSurface()
            self?.scratchSurfaces.append(surface)
            return surface
        },
        startShell: { _, _, _, _, _ in })

    isolated deinit {
        for moved in openedTabs {
            moved.pane.content.end(by: .agent)
            for float in moved.floats { float.content.end(by: .agent) }
        }
        floats.shutdown(by: .agent)
        tabA.shutdown()
        tabB.shutdown()
    }

    private func handover(startShell: @escaping (SinglePaneContainer) -> Void = { _ in }) -> PaneHandover {
        PaneHandover(
            tab: { [self] id in
                switch id {
                case tabAID: tabA.tab
                case tabBID: tabB.tab
                default: nil
                }
            },
            floats: floats, floatSize: { NSSize(width: 640, height: 420) },
            startShell: startShell,
            openTab: { [self] moved in
                openedTabs.append(moved)
                return newTabID
            })
    }

    private func startScratch(in id: TabID) {
        floats.startScratch(
            in: id, config: ShellLaunch.shell(cwd: nil), on: .thisMac, size: NSSize(width: 640, height: 420),
            start: { _, _, _, _ in })
    }

    @Test func aPaneSwapsWithAnotherTabsScratch_andBothRelabel() throws {
        tabA.tab.split(.vertical)
        tabA.settle()
        startScratch(in: tabBID)
        let moving = try #require(tabA.tab.paneHandles.last)
        let displaced = try #require(floats.scratch(in: tabBID))
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: moving.token, tab: tabAID, location: .tree),
            place: .container(SinglePaneContainer(tab: tabBID, drawer: nil)),
            workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .stays, focus: .stays)

        let handed = try handover().perform(plan, moving: moving).get()

        #expect(handed.tab == tabBID)
        #expect(handed.relabeled.count == 2)
        #expect(handed.surfaces == [moving.surfaceID, displaced.surfaceID].compactMap(\.self))
        #expect(floats.scratch(in: tabBID)?.surface === moving.surface)
        #expect(floats.scratch(in: tabBID)?.token == moving.token)
        #expect(tabA.tab.paneHandles.contains { $0.token == displaced.token && $0.surface === displaced.surface })
    }

    @Test func scratchAndADrawerSwapLive() throws {
        tabA.tab.toggleDrawer(.bottom)
        tabA.settle()
        startScratch(in: tabAID)
        let scratchPane = try #require(floats.scratch(in: tabAID))
        let drawerPane = try #require(tabA.tab.drawerHandle(.bottom))
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: scratchPane.token, tab: tabAID, location: .scratch),
            place: .container(SinglePaneContainer(tab: tabAID, drawer: .bottom)),
            workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .stays, focus: .stays)

        let handed = try handover().perform(plan, moving: scratchPane).get()

        #expect(handed.tab == tabAID)
        #expect(handed.relabeled.count == 2)
        #expect(tabA.tab.drawerHandle(.bottom)?.surface === scratchPane.surface)
        #expect(floats.scratch(in: tabAID)?.surface === drawerPane.surface)
    }

    @Test func aScratchPaneMovesToItsTabsLayout_andStaysPutWhenLayoutHasNoRoom() throws {
        startScratch(in: tabAID)
        let scratchPane = try #require(floats.scratch(in: tabAID))
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: scratchPane.token, tab: tabAID, location: .scratch),
            place: .layout(tabAID, .rootEnd), workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .stays,
            focus: .pane)

        tabA.resize(to: NSSize(width: 500, height: 600))
        if case .failure(.noRoom) = handover().perform(plan, moving: scratchPane) {
        } else {
            Issue.record("expected .noRoom refusal")
        }
        #expect(floats.scratch(in: tabAID)?.token == scratchPane.token)

        tabA.resize(to: NSSize(width: 2000, height: 1000))
        let handed = try handover().perform(plan, moving: scratchPane).get()
        #expect(handed.tab == tabAID)
        #expect(handed.relabeled.count == 1)
        #expect(floats.scratch(in: tabAID) == nil)
        #expect(tabA.tab.paneHandles.contains { $0.token == scratchPane.token && $0.surface === scratchPane.surface })
    }

    @Test func anOnlyPaneIntoAnEmptyContainerStartsAShell_orRefusesWhenNoneStarts() throws {
        let only = try #require(tabA.tab.paneHandles.first)
        let container = SinglePaneContainer(tab: tabAID, drawer: .bottom)
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: only.token, tab: tabAID, location: .tree, isOnlyTiled: true),
            place: .container(container), workspace: WorkspaceID(raw: 1), startsShell: true, sourceTab: .stays,
            focus: .pane)

        if case .failure(.notStarted) = handover(startShell: { _ in }).perform(plan, moving: only) {
        } else {
            Issue.record("expected .notStarted when startShell leaves container empty")
        }

        let handed = try handover(startShell: { [self] slot in
            guard let edge = slot.drawer else { return }
            tabA.tab.startDrawer(edge, command: nil, cwd: nil)
        }).perform(plan, moving: only).get()

        #expect(handed.tab == tabAID)
        #expect(tabA.tab.drawerHandle(.bottom)?.surface === only.surface)
        #expect(tabA.tab.paneHandles.contains { $0.location == .tree && $0.token != only.token })
    }

    @Test func aPaneMovesToAFloatOnSameOrOtherTab_withItsFollowingFloats() throws {
        let only = try #require(tabA.tab.paneHandles.first)
        let child = tabA.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        tabA.tab.updateRecord(pane: child) { $0.parent = only.token }
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(
                token: only.token, tab: tabAID, location: .tree, isOnlyTiled: true, floats: [child]),
            place: .float(over: tabAID), workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .takesNewShell,
            focus: .pane)

        let handed = try handover().perform(plan, moving: only).get()

        #expect(handed.tab == tabAID)
        #expect(handed.relabeled.isEmpty)
        let floatsNow = tabA.tab.paneHandles.filter { $0.location == .float }.map(\.token)
        #expect(floatsNow == [only.token, child])
        #expect(tabA.tab.paneHandles.contains { $0.location == .tree && $0.token != only.token })

        let other = try #require(tabB.tab.paneHandles.first)
        let crossTab = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: other.token, tab: tabBID, location: .tree, isOnlyTiled: true),
            place: .float(over: tabAID), workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .closes,
            focus: .pane)
        let crossHanded = try handover().perform(crossTab, moving: other).get()
        #expect(crossHanded.tab == tabAID)
        #expect(crossHanded.relabeled.count == 1)
        #expect(tabA.tab.paneHandles.contains { $0.location == .float && $0.token == other.token })
    }

    @Test func aMissingSourceOrRequiredTargetReturnsGoneWithoutReleasingThePane() throws {
        let pane = try #require(tabA.tab.paneHandles.first)
        let missingTarget = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: pane.token, tab: tabAID, location: .tree),
            place: .float(over: TabID(99)), workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .stays,
            focus: .pane)

        if case .failure(.gone) = handover().perform(missingTarget, moving: pane) {
        } else {
            Issue.record("expected .gone for missing float tab")
        }
        #expect(tabA.tab.paneHandles.map(\.token) == [pane.token])
    }

    @Test func aSecondScratchOpensAsANewTabWhenTheLayoutHasNoRoom() throws {
        floats.toggle(.scratch)
        try #require(scratchSurfaces.first).hasTakenInput = true
        tabA.resize(to: NSSize(width: 500, height: 600))
        var landedTab: TabID?

        floats.adoptScratch(
            in: tabAID, on: .thisMac, size: NSSize(width: 640, height: 420),
            start: { [self] in startScratch(in: tabAID) },
            overflow: { [self] pane in
                landedTab = handover().land((pane, []), at: .layout(tabAID, .rootEnd))
            })

        #expect(landedTab == newTabID)
        #expect(openedTabs.count == 1)
        #expect(openedTabs.first?.pane.content.terminal === scratchSurfaces.last)
        #expect(floats.scratch(in: tabAID)?.surface === scratchSurfaces.first)
    }
}
