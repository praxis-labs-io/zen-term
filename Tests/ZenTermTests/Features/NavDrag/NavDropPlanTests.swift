import CoreGraphics
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A nav 200 wide over a bar at y 600. Workspace 1 heads worktrees 2 and 3, a closed workspace heads worktree 5, and
// workspace 7 is on another machine. The bar shows workspace 1's tabs 10, 11 and 12, each 100 wide.
@Suite(.leakChecked)
@MainActor
struct NavDropPlanTests {
    typealias Plan = NavDropPlan
    private let one = WorkspaceID(raw: 1)
    private let two = WorkspaceID(raw: 2)
    private let three = WorkspaceID(raw: 3)
    private let four = WorkspaceID(raw: 4)
    private let five = WorkspaceID(raw: 5)
    private let six = WorkspaceID(raw: 6)
    private let seven = WorkspaceID(raw: 7)
    private let tabs = [TabID(10), TabID(11), TabID(12)]

    private static func row(_ place: Int) -> CGRect { CGRect(x: 0, y: 100 + place * 30, width: 200, height: 30) }
    private static func chip(_ place: Int) -> CGRect { CGRect(x: 212 + place * 104, y: 604, width: 100, height: 28) }

    private var rows: [Plan.Row] {
        [
            Plan.Row(id: one, machine: nil, frame: Self.row(0)), Plan.Row(id: two, machine: nil, frame: Self.row(1)),
            Plan.Row(id: three, machine: nil, frame: Self.row(2)),
            Plan.Row(id: four, machine: nil, frame: Self.row(3)),
            Plan.Row(id: five, machine: nil, frame: Self.row(4), isHeading: true),
            Plan.Row(id: five, machine: nil, frame: Self.row(5)), Plan.Row(id: six, machine: nil, frame: Self.row(6)),
            Plan.Row(id: seven, machine: "air", frame: Self.row(8)),
        ]
    }

    private func plan(
        _ item: Plan.Item, showing workspace: WorkspaceID? = nil, on barMachine: String? = nil,
        rows: [Plan.Row]? = nil, peers: [[WorkspaceID]]? = nil, arrivals: [TabID: Plan.Arrival] = [:]
    ) -> Plan {
        Plan(
            item: item, machine: nil,
            bar: Plan.Bar(
                workspace: workspace ?? one, shownTab: tabs[0], machine: barMachine,
                frame: CGRect(x: 200, y: 600, width: 800, height: 36),
                chips: tabs.enumerated().map { Plan.Chip(id: $1, frame: Self.chip($0)) }),
            sidebar: CGRect(x: 0, y: 0, width: 200, height: 600), nav: CGRect(x: 0, y: 50, width: 200, height: 500),
            rows: rows ?? self.rows,
            peers: peers ?? [[one, two, three], [four], [five], [six]], arrival: { arrivals[$0] ?? .takes })
    }

    private func pane(opensTabHere: Bool = true) -> Plan.Item { .pane(in: one, opensTabHere: opensTabHere) }

    private func at(chip place: Int, _ share: CGFloat = 0.5) -> CGPoint {
        CGPoint(x: Self.chip(place).minX + share * 100, y: 610)
    }

    private func at(row place: Int, _ share: CGFloat = 0.5) -> CGPoint {
        CGPoint(x: 100, y: Self.row(place).minY + share * 30)
    }

    @Test(arguments: [
        (0, 1, 0.7, 1), (0, 2, 0.7, 2), (0, 2, 0.3, 1), (2, 0, 0.3, -2), (2, 0, 0.7, -1), (1, 0, 0.2, -1),
    ])
    func aTabReordersPastEachChipWhoseMiddleThePointerPassed(from: Int, over: Int, share: Double, step: Int) {
        let answer = plan(.tab(tabs[from], in: one)).answer(at: at(chip: over, share))
        #expect(answer.drop == .step(step))
        #expect(answer.holds == nil)
        let landing = Self.chip(from + step)
        let edge = step > 0 ? landing.maxX + 2 : landing.minX - 2
        #expect(answer.shows == .line(CGRect(x: edge - 1, y: 604, width: 2, height: 28)))
    }

    @Test func aTabGoesLastPastTheEndOfTheBar_andNowhereOnItsOwnPlace() {
        #expect(plan(.tab(tabs[0], in: one)).answer(at: CGPoint(x: 900, y: 610)).drop == .step(2))
        #expect(plan(.tab(tabs[1], in: one)).answer(at: at(chip: 1)) == Plan.Answer())
        #expect(plan(.tab(tabs[1], in: one)).answer(at: at(chip: 0, 0.8)) == Plan.Answer())
    }

    @Test func aTabMovesToAWorkspaceRow_andShowsThatWorkspaceOnAHold() {
        let plan = plan(.tab(tabs[0], in: one))
        #expect(
            plan.answer(at: at(row: 3))
                == Plan.Answer(shows: .takes(Self.row(3)), drop: .into(.workspace(four)), holds: .workspace(four)))
        #expect(plan.answer(at: at(row: 0)) == Plan.Answer())
        let away = self.plan(.tab(tabs[0], in: one), showing: four)
        #expect(away.answer(at: at(row: 0)) == Plan.Answer(holds: .workspace(one)), "its own row shows it again")
        #expect(away.answer(at: at(row: 3)).holds == nil, "the workspace on screen needs no hold")
    }

    @Test func aTabDroppedOnAPaneOrOnAnotherWorkspacesBarDoesNothing() {
        #expect(plan(.tab(tabs[0], in: one)).answer(at: CGPoint(x: 500, y: 300)) == Plan.Answer())
        let elsewhere = plan(.tab(TabID(99), in: four))
        #expect(elsewhere.answer(at: at(chip: 1)) == Plan.Answer())
        #expect(elsewhere.answer(at: at(row: 0)).drop == .into(.workspace(one)), "its row still takes it")
    }

    @Test func aPaneJoinsTheTabWhoseChipItIsOver_andAShownTabNeedsNoHold() {
        #expect(
            plan(pane()).answer(at: at(chip: 1))
                == Plan.Answer(shows: .takes(Self.chip(1)), drop: .into(.tab(tabs[1])), holds: .tab(tabs[1])))
        #expect(plan(pane()).answer(at: at(chip: 0)).holds == nil)
    }

    @Test func aTabWithNoRoomDimsAndStillShowsOnAHold_soADrawerThereCanTakeThePane() {
        let answer = plan(pane(), arrivals: [tabs[1]: .full]).answer(at: at(chip: 1))
        #expect(answer == Plan.Answer(shows: .refused(Self.chip(1)), holds: .tab(tabs[1])))
    }

    @Test func aTabInFocusModeDimsAndNeverShows() {
        let answer = plan(pane(), arrivals: [tabs[1]: .inFocusMode]).answer(at: at(chip: 1))
        #expect(answer == Plan.Answer(shows: .refused(Self.chip(1))))
    }

    @Test func thePanesOwnChipTakesNothing_andShowsItsTabAgainOnAHold() {
        let plan = plan(pane(), arrivals: [tabs[0]: .isHere, tabs[2]: .isHere])
        #expect(plan.answer(at: at(chip: 0)) == Plan.Answer())
        #expect(plan.answer(at: at(chip: 2)) == Plan.Answer(holds: .tab(tabs[2])))
    }

    @Test func theEmptyEndOfTheBarOpensANewTab_unlessThePaneIsItsTabsOnlyOneHere() {
        let end = CGPoint(x: 700, y: 610)
        let answer = plan(pane()).answer(at: end)
        #expect(answer.drop == .into(.workspace(one)))
        #expect(answer.shows == .takes(CGRect(x: 524, y: 604, width: TabChip.minWidth, height: 28)))
        #expect(plan(pane(opensTabHere: false)).answer(at: end) == Plan.Answer())
        #expect(
            plan(pane(opensTabHere: false), showing: four).answer(at: end).drop == .into(.workspace(four)),
            "another workspace's bar takes it")
    }

    @Test func theGapBetweenTwoChipsTakesNoPane() {
        #expect(plan(pane()).answer(at: CGPoint(x: 314, y: 610)) == Plan.Answer())
    }

    @Test func aPaneOpensATabInTheWorkspaceWhoseRowItIsOver() {
        #expect(plan(pane()).answer(at: at(row: 3)).drop == .into(.workspace(four)))
        #expect(plan(pane()).answer(at: at(row: 3)).holds == .workspace(four))
        #expect(plan(pane()).answer(at: at(row: 0)).drop == .into(.workspace(one)))
        #expect(plan(pane()).answer(at: at(row: 0)).holds == nil)
        #expect(
            plan(pane(opensTabHere: false)).answer(at: at(row: 0)) == Plan.Answer(shows: .refused(Self.row(0))))
    }

    @Test func aTargetOnAnotherMachineDims_andNeverShows() {
        let dims = Plan.Answer(shows: .refused(Self.row(8)))
        #expect(plan(pane()).answer(at: at(row: 8)) == dims)
        #expect(plan(.tab(tabs[0], in: one)).answer(at: at(row: 8)) == dims)
        let away = plan(pane(), showing: seven, on: "air")
        #expect(away.answer(at: at(chip: 1)) == Plan.Answer(shows: .refused(Self.chip(1))))
        #expect(away.answer(at: CGPoint(x: 700, y: 610)) == Plan.Answer())
    }

    @Test func aClosedWorkspacesRowTakesNothing() {
        #expect(plan(pane()).answer(at: at(row: 4)) == Plan.Answer())
        #expect(plan(.tab(tabs[0], in: one)).answer(at: at(row: 4)) == Plan.Answer())
    }

    @Test func theSidebarAndTheTabBarCoverThePanes_whereNothingTakesTheDropToo() {
        let plan = plan(pane())
        for point in [at(row: 8), CGPoint(x: 100, y: 10), at(chip: 0)] {
            #expect(plan.coversPanes(at: point))
        }
        #expect(!plan.coversPanes(at: CGPoint(x: 500, y: 300)))
    }

    @Test func aRowScrolledOutOfTheNavTakesNothing() {
        let hidden = CGRect(x: 0, y: 560, width: 200, height: 30)
        let plan = plan(pane(), rows: [Plan.Row(id: four, machine: nil, frame: hidden)])
        #expect(plan.answer(at: CGPoint(x: 100, y: 570)) == Plan.Answer())
    }

    @Test(arguments: [
        (1, 3, 0.8, 1, 220.0), (1, 5, 0.9, 2, 280), (1, 6, 0.8, 3, 310), (6, 4, 0.8, -1, 220), (6, 0, 0.1, -3, 100),
        (4, 1, 0.4, -1, 100),
    ])
    func aWorkspaceReordersPastWholeBlocks_aClosedOnesRowIncluded(
        id: Int, over: Int, share: Double, step: Int, line: Double
    ) {
        let answer = plan(.workspace(WorkspaceID(raw: id), isWorktree: false)).answer(at: at(row: over, share))
        #expect(answer.drop == .step(step))
        #expect(answer.shows == .line(CGRect(x: 0, y: line - 1, width: 200, height: 2)))
        #expect(answer.holds == nil)
    }

    @Test(arguments: [
        (4, 0.2, 0, Double?.none), (5, 0.8, 0, nil), (3, 0.2, -1, 190), (0, 0.2, -2, 100), (6, 0.8, 1, 310),
    ])
    func aClosedWorkspacesRow_dragsItsWholeBlock(over: Int, share: Double, step: Int, line: Double?) {
        let answer = plan(.workspace(five, isWorktree: false)).answer(at: at(row: over, share))
        #expect(answer.drop == (step == 0 ? nil : .step(step)))
        #expect(answer.shows == line.map { .line(CGRect(x: 0, y: $0 - 1, width: 200, height: 2)) } ?? .nothing)
        #expect(answer.holds == nil)
    }

    @Test func aWorktreeUnderAClosedWorkspace_neverLandsAboveItsHeadingOrOutsideItsBlock() {
        let rows = [
            Plan.Row(id: two, machine: nil, frame: Self.row(0), isHeading: true),
            Plan.Row(id: two, machine: nil, frame: Self.row(1)), Plan.Row(id: three, machine: nil, frame: Self.row(2)),
            Plan.Row(id: four, machine: nil, frame: Self.row(3)),
        ]
        let plan = plan(.workspace(three, isWorktree: true), rows: rows, peers: [[two], [three]])
        #expect(plan.answer(at: at(row: 1, 0.2)).drop == .step(-1))
        #expect(plan.answer(at: at(row: 1, 0.2)).shows == .line(CGRect(x: 0, y: 129, width: 200, height: 2)))
        #expect(plan.answer(at: at(row: 0)) == Plan.Answer())
        #expect(plan.answer(at: at(row: 3)) == Plan.Answer())
    }

    @Test func aWorkspaceCannotLandOutsideItsMachinesSection() {
        let plan = plan(.workspace(one, isWorktree: false))
        #expect(plan.answer(at: CGPoint(x: 100, y: 317)).drop == .step(3), "just past the last row is still the end")
        #expect(plan.answer(at: CGPoint(x: 100, y: 319)) == Plan.Answer())
        #expect(plan.answer(at: at(row: 8)) == Plan.Answer())
        #expect(plan.answer(at: at(chip: 1)) == Plan.Answer(), "the tab bar takes no workspace")
        #expect(plan.answer(at: CGPoint(x: 500, y: 160)) == Plan.Answer(), "nor do the panes")
    }

    @Test func aWorktreeReordersInItsBlock_andNowhereElse() {
        let up = plan(.workspace(three, isWorktree: true), peers: [[two], [three]])
        #expect(up.answer(at: at(row: 1, 0.2)).drop == .step(-1))
        #expect(up.answer(at: at(row: 1, 0.2)).shows == .line(CGRect(x: 0, y: 129, width: 200, height: 2)))
        #expect(up.answer(at: at(row: 0, 0.3)) == Plan.Answer(), "never above its workspace")
        let down = plan(.workspace(two, isWorktree: true), peers: [[two], [three]])
        #expect(down.answer(at: at(row: 2, 0.8)).drop == .step(1))
        #expect(down.answer(at: at(row: 3)) == Plan.Answer(), "never in the block below")
    }

    @Test func aFoldedSectionReordersNothing_sinceItShowsOnlyTheCurrentRow() {
        let folded = plan(
            .workspace(four, isWorktree: false), rows: [Plan.Row(id: four, machine: nil, frame: Self.row(0))])
        #expect(folded.answer(at: at(row: 0, 0.1)) == Plan.Answer())
    }
}
