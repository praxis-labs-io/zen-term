import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class WorkspaceOrderTests: XCTestCase {
    private func listed(_ ids: String...) -> [TerminalKit.Machine] {
        ids.map { TerminalKit.Machine(id: $0, name: $0, state: .connected) }
    }

    private func workspace(_ raw: Int) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: false, name: "Workspace \(raw)",
            folder: URL(fileURLWithPath: "/tmp/\(raw)"), firstTab: TabID(raw))
    }

    private func id(_ raw: Int) -> WorkspaceID { WorkspaceID(raw: raw) }

    private func repo(_ raw: Int, on machine: String?, at folder: String) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: true, name: "repo", folder: URL(fileURLWithPath: folder),
            firstTab: TabID(raw), machineID: machine)
    }

    private func worktree(_ raw: Int, on machine: String?, of folder: String) -> WorkspaceController {
        let parent = Workspace(title: "repo", path: URL(fileURLWithPath: folder), tabs: [], env: [:])
        let path = URL(fileURLWithPath: "\(folder)-wt\(raw)")
        return WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: false, name: nil, folder: path, firstTab: TabID(raw),
            origin: WorktreeOrigin(
                parent: parent, worktree: Worktree(path: path, branch: "wt\(raw)", head: "", isLocked: false)),
            machineID: machine)
    }

    func test_sections_putThisMacFirst_thenEachMachineInTheOrderAdded() {
        let order = WorkspaceOrder(
            [
                repo(1, on: "air", at: "/a"), repo(2, on: nil, at: "/b"), repo(3, on: "mini", at: "/c"),
                repo(4, on: "air", at: "/d"),
            ],
            machines: listed("mini", "air", "studio"))

        XCTAssertEqual(order.sections.map(\.machine), [nil, "mini", "air", "studio"])
        XCTAssertEqual(
            order.sections.map(\.entries),
            [[.workspace(id(2))], [.workspace(id(3))], [.workspace(id(1)), .workspace(id(4))], []],
            "a listed machine with no workspace still gets its section")
        XCTAssertEqual(order.navigableWorkspaces, [id(2), id(3), id(1), id(4)], "numbers run across sections")
    }

    func test_aMachineTheServerHasNotListed_comesAfterTheListedOnes() {
        let order = WorkspaceOrder(
            [repo(1, on: "air", at: "/a"), repo(2, on: "mini", at: "/b")], machines: listed("mini"))

        XCTAssertEqual(order.sections.map(\.machine), [nil, "mini", "air"])
    }

    func test_oneMachine_isOneSection() {
        let order = WorkspaceOrder([repo(1, on: nil, at: "/a")])

        XCTAssertEqual(
            order.sections, [WorkspaceOrder.Section(machine: nil, machineName: nil, entries: [.workspace(id(1))])])
    }

    func test_aWorktree_staysUnderItsFolder_insideItsMachine() {
        let order = WorkspaceOrder(
            [
                repo(1, on: nil, at: "/src/app"), worktree(2, on: "air", of: "/src/app"),
                repo(3, on: "air", at: "/src/app"), worktree(4, on: nil, of: "/src/app"),
            ],
            machines: listed("air"))

        XCTAssertEqual(order.sections[0].entries, [.workspace(id(1)), .worktree(id(4))])
        XCTAssertEqual(
            order.sections[1].entries, [.workspace(id(3)), .worktree(id(2))],
            "the same folder on another machine is another group")
    }

    func test_next_fromTheLastWorkspace_wrapsToTheFirst() {
        let order = WorkspaceOrder([workspace(1), workspace(2)])

        XCTAssertEqual(order.stop(after: id(2), 1), id(1))
        XCTAssertEqual(order.stop(after: id(1), -1), id(2))
    }

    func test_theOnlyStop_hasNoNeighbour() {
        let order = WorkspaceOrder([workspace(1)])

        XCTAssertNil(order.stop(after: id(1), 1))
        XCTAssertNil(order.stop(after: id(1), 0))
    }

    func test_aMachineWithANewerLayout_hasASection_evenWithNoWorkspace() {
        let order = WorkspaceOrder([repo(1, on: nil, at: "/a")], machines: [], newerLayout: ["air"])

        XCTAssertEqual(order.sections.map(\.machine), [nil, "air"])
        XCTAssertEqual(order.sections[1].entries, [])
    }

    func test_aWorkspaceStillOpenOnAMachineWhoseLayoutTurnedNewer_keepsItsRowAndStop() {
        let order = WorkspaceOrder(
            [repo(1, on: nil, at: "/a"), repo(2, on: "air", at: "/b")], machines: listed("air"), newerLayout: ["air"])

        XCTAssertEqual(order.navigableWorkspaces, [id(1), id(2)])
    }

    private func ids(_ workspaces: [WorkspaceController]?) -> [Int]? { workspaces?.map(\.id.raw) }

    func test_aWorkspaceOpeningAtAFolder_joinsThatFoldersBlockOnItsOwnMachineOnly() {
        let list = [repo(1, on: "air", at: "/repo"), repo(2, on: nil, at: "/repo"), repo(3, on: nil, at: "/other")]

        XCTAssertEqual(ids(WorkspaceOrder.adding(worktree(4, on: nil, of: "/repo"), to: list)), [1, 2, 4, 3])
        XCTAssertEqual(ids(WorkspaceOrder.adding(worktree(4, on: "air", of: "/repo"), to: list)), [1, 4, 2, 3])
        XCTAssertEqual(ids(WorkspaceOrder.adding(workspace(4), to: list)), [1, 2, 3, 4])
    }

    func test_aFolderKeepsItsPlace_whenItsWorkspaceClosesAndReopensUnderAnOpenWorktree() {
        var list = [repo(1, on: nil, at: "/repo"), repo(2, on: nil, at: "/other")]
        list = WorkspaceOrder.adding(worktree(3, on: nil, of: "/repo"), to: list)
        list.removeAll { $0.id == id(1) }

        XCTAssertEqual(WorkspaceOrder(list).navigableWorkspaces, [id(3), id(2)])

        list = WorkspaceOrder.adding(repo(4, on: nil, at: "/repo"), to: list)
        XCTAssertEqual(WorkspaceOrder(list).entries, [.workspace(id(4)), .worktree(id(3)), .workspace(id(2))])
    }

    func test_aMove_takesTheWorkspaceAndItsWorktreesAsOneBlock() {
        let list = [
            repo(1, on: nil, at: "/a"), worktree(2, on: nil, of: "/a"),
            repo(3, on: nil, at: "/b"), worktree(4, on: nil, of: "/b"), workspace(5),
        ]

        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(1)), by: 1, in: list)), [3, 4, 1, 2, 5])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(5)), by: -1, in: list)), [1, 2, 5, 3, 4])
    }

    func test_aMovedWorktree_reordersInsideItsBlock_andStopsAtTheBlocksEnds() {
        let list = [
            repo(1, on: nil, at: "/a"), worktree(2, on: nil, of: "/a"), worktree(3, on: nil, of: "/a"),
            worktree(4, on: nil, of: "/a"), repo(5, on: nil, at: "/b"), worktree(6, on: nil, of: "/b"),
        ]

        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(2)), by: 1, in: list)), [1, 3, 2, 4, 5, 6])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(2)), by: .max, in: list)), [1, 3, 4, 2, 5, 6])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(4)), by: .min, in: list)), [1, 4, 2, 3, 5, 6])
        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(2)), by: -1, in: list), "it never goes above its workspace")
        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(4)), by: 1, in: list), "it never enters the block below")
        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(6)), by: -1, in: list), "it never enters the block above")
    }

    func test_aWorktreeUnderAClosedWorkspace_reordersAmongItsPeers() {
        let list = [worktree(1, on: nil, of: "/a"), workspace(2), worktree(3, on: nil, of: "/a")]

        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(3)), by: -1, in: list)), [3, 2, 1])
        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(1)), by: -1, in: list))
    }

    private func heading(_ folder: String, on machine: String? = nil) -> SidebarRowID {
        .ghost(folder, machine: machine)
    }

    func test_aClosedWorkspacesRow_movesItsWorktreesAsOneBlock_andTheOrderHoldsFromTheLayoutsKeys() throws {
        let list = [
            workspace(1), worktree(2, on: nil, of: "/a"), worktree(3, on: nil, of: "/a"),
            repo(4, on: nil, at: "/b"), worktree(5, on: nil, of: "/b"),
        ]

        let down = try XCTUnwrap(WorkspaceOrder.moving(heading("/a"), by: 1, in: list))
        XCTAssertEqual(ids(down), [1, 4, 5, 2, 3])
        XCTAssertEqual(ids(WorkspaceOrder.arranging(list, by: down.map(\.key))), [1, 4, 5, 2, 3])
        XCTAssertEqual(ids(WorkspaceOrder.moving(heading("/a"), by: -1, in: list)), [2, 3, 1, 4, 5])
        XCTAssertNil(WorkspaceOrder.moving(heading("/a"), by: 1, in: down), "it stops at the section's end")
    }

    func test_aClosedWorkspacesRow_movesOnlyTheBlockOnItsOwnMachine() {
        let list = [
            worktree(1, on: "air", of: "/a"), worktree(2, on: nil, of: "/a"), workspace(3),
            repo(4, on: "air", at: "/b"),
        ]

        XCTAssertEqual(ids(WorkspaceOrder.moving(heading("/a"), by: 1, in: list)), [1, 3, 2, 4])
        XCTAssertEqual(ids(WorkspaceOrder.moving(heading("/a", on: "air"), by: 1, in: list)), [4, 2, 3, 1])
    }

    func test_onlyAnOpenWorktreesRow_staysInItsBlock() {
        let list = [repo(1, on: nil, at: "/a"), worktree(2, on: nil, of: "/a"), worktree(3, on: nil, of: "/b")]

        XCTAssertTrue(WorkspaceOrder.staysInBlock(.workspace(id(2)), in: list))
        XCTAssertTrue(WorkspaceOrder.staysInBlock(.workspace(id(3)), in: list))
        XCTAssertFalse(WorkspaceOrder.staysInBlock(.workspace(id(1)), in: list))
        XCTAssertFalse(WorkspaceOrder.staysInBlock(heading("/b"), in: list))
    }

    func test_aClosedWorkspacesRow_namesNothingOnceItsLastWorktreeCloses() {
        XCTAssertNil(WorkspaceOrder.member(at: heading("/a"), in: [workspace(1)]))
        XCTAssertNil(WorkspaceOrder.moving(heading("/a"), by: 1, in: [workspace(1), workspace(2)]))
    }

    func test_aSecondWorkspaceAtAFolder_opensBesideTheFirst_andMovesAsTheRowItIs() {
        let second = repo(4, on: nil, at: "/a")
        let list = WorkspaceOrder.adding(
            second, to: [repo(1, on: nil, at: "/a"), worktree(2, on: nil, of: "/a"), repo(3, on: nil, at: "/b")])

        XCTAssertEqual(WorkspaceOrder(list).navigableWorkspaces, [id(1), id(2), id(4), id(3)])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(4)), by: 1, in: list)), [1, 2, 3, 4])
    }

    func test_aMove_stopsAtTheEndsOfItsMachinesSection_andLeavesTheOtherMachinesAlone() {
        let list = [
            repo(1, on: "air", at: "/a"), repo(2, on: nil, at: "/b"), repo(3, on: "air", at: "/c"),
            repo(4, on: nil, at: "/d"), repo(5, on: "air", at: "/e"),
        ]

        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(2)), by: -1, in: list))
        XCTAssertNil(WorkspaceOrder.moving(.workspace(id(5)), by: 1, in: list))
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(2)), by: 1, in: list)), [1, 4, 3, 2, 5])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(1)), by: .max, in: list)), [3, 2, 5, 4, 1])
        XCTAssertEqual(ids(WorkspaceOrder.moving(.workspace(id(5)), by: .min, in: list)), [5, 2, 1, 4, 3])
    }

    func test_arrangingByAnotherWritersList_leavesAWorkspaceItDoesNotNameInItsPlace() {
        let list = [workspace(1), workspace(2), workspace(3)]

        XCTAssertEqual(ids(WorkspaceOrder.arranging(list, by: [list[2].key, UUID(), list[0].key])), [3, 2, 1])
    }

    func test_aSectionTakesItsMachinesListedName_andAnUnlistedOneItsLastKnownName() {
        let gone = "id-gone-\(UUID().uuidString)"
        MachineNames.remember("pro", for: gone)
        let order = WorkspaceOrder(
            [repo(1, on: "id-air", at: "/a"), repo(2, on: gone, at: "/b")],
            machines: [TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)])

        XCTAssertEqual(order.sections.map(\.machine), [nil, "id-air", gone])
        XCTAssertEqual(order.sections.map(\.machineName), [nil, "laptop", "pro"])
    }

    func test_foldKey_requiresMultipleSections_nonEmptyEntries_andListedRemoteMachine() {
        let solo = WorkspaceOrder([repo(1, on: nil, at: "/a")])
        XCTAssertNil(solo.foldKey(for: solo.sections[0], listed: nil))

        let air = TerminalKit.Machine(id: "air", name: "air", state: .connected)
        let empty = TerminalKit.Machine(id: "empty", name: "empty", state: .unreachable)
        let order = WorkspaceOrder(
            [repo(1, on: nil, at: "/a"), repo(2, on: "air", at: "/b"), repo(3, on: "unlisted", at: "/c")],
            machines: [air, empty])

        XCTAssertEqual(order.foldKey(for: order.sections[0], listed: nil), SidebarFolds.thisMac)
        XCTAssertEqual(order.foldKey(for: order.sections[1], listed: air), "air")
        XCTAssertNil(order.foldKey(for: order.sections[2], listed: empty))
        XCTAssertNil(order.foldKey(for: order.sections[3], listed: nil))

        let emptyThisMac = WorkspaceOrder([repo(2, on: "air", at: "/b")], machines: [air])
        XCTAssertNil(emptyThisMac.foldKey(for: emptyThisMac.sections[0], listed: nil))
        XCTAssertEqual(emptyThisMac.foldKey(for: emptyThisMac.sections[1], listed: air), "air")
    }

    func test_foldedMachines_ignoresRememberedThisMacFold_whenOnlyOneMachineExists() throws {
        let folds = SidebarFolds(defaults: try TemporaryDefaults.make())
        folds.setFolded(true, SidebarFolds.thisMac)
        let order = WorkspaceOrder([repo(1, on: nil, at: "/a"), repo(2, on: nil, at: "/b")])

        let folded = order.foldedMachines(machines: [], folds: folds)

        XCTAssertTrue(folded.isEmpty)
        XCTAssertEqual(order.navigableWorkspaces(skipping: folded), [id(1), id(2)])
    }

    func test_foldedMachines_skipsEmptyAndUnlistedSections_andHonorsOfflineAndThisMac() throws {
        let folds = SidebarFolds(defaults: try TemporaryDefaults.make())
        folds.setFolded(true, SidebarFolds.thisMac)
        folds.setFolded(true, "empty")
        folds.setFolded(true, "unlisted")
        folds.setFolded(false, "pro", state: .unreachable)
        let machines = [
            TerminalKit.Machine(id: "empty", name: "empty", state: .connected),
            TerminalKit.Machine(id: "mini", name: "mini", state: .unreachable),
            TerminalKit.Machine(id: "pro", name: "pro", state: .unreachable),
            TerminalKit.Machine(id: "lab", name: "lab", state: .connecting),
        ]
        let order = WorkspaceOrder(
            [
                repo(1, on: nil, at: "/a"),
                repo(2, on: "mini", at: "/b"),
                repo(3, on: "pro", at: "/c"),
                repo(4, on: "lab", at: "/d"),
                repo(5, on: "unlisted", at: "/e"),
            ],
            machines: machines)

        XCTAssertEqual(order.foldedMachines(machines: machines, folds: folds), [nil, "mini"])

        let emptyThisMac = WorkspaceOrder([repo(2, on: "mini", at: "/b")], machines: machines)
        XCTAssertEqual(emptyThisMac.foldedMachines(machines: machines, folds: folds), ["mini"])
    }

    func test_navigableWorkspacesAndPosition_skipFoldedMachines_andOmitFoldedIDs() {
        let order = WorkspaceOrder(
            [
                repo(1, on: nil, at: "/a"), repo(2, on: nil, at: "/b"),
                repo(3, on: "air", at: "/c"), repo(4, on: "air", at: "/d"),
                repo(5, on: "mini", at: "/e"),
            ],
            machines: listed("air", "mini"))

        XCTAssertEqual(order.navigableWorkspaces, [id(1), id(2), id(3), id(4), id(5)])
        XCTAssertEqual(order.navigableWorkspaces(skipping: ["air"]), [id(1), id(2), id(5)])
        XCTAssertEqual(order.position(of: id(1), skipping: ["air"]), 0)
        XCTAssertEqual(order.position(of: id(2), skipping: ["air"]), 1)
        XCTAssertNil(order.position(of: id(3), skipping: ["air"]))
        XCTAssertNil(order.position(of: id(4), skipping: ["air"]))
        XCTAssertEqual(order.position(of: id(5), skipping: ["air"]), 2)

        XCTAssertEqual(order.navigableWorkspaces(skipping: [nil]), [id(3), id(4), id(5)])
        XCTAssertNil(order.position(of: id(1), skipping: [nil]))
        XCTAssertEqual(order.position(of: id(3), skipping: [nil]), 0)
    }

    func test_stop_skipsFoldedMachines_stepsOutOfFoldedActive_andStaysPutWhenNoOtherUnfoldedExists() {
        let order = WorkspaceOrder(
            [
                repo(1, on: nil, at: "/a"),
                repo(2, on: "air", at: "/b"), repo(3, on: "air", at: "/c"),
                repo(4, on: "mini", at: "/d"),
            ],
            machines: listed("air", "mini"))

        XCTAssertEqual(order.stop(after: id(1), 1, skipping: ["air"]), id(4))
        XCTAssertEqual(order.stop(after: id(1), -1, skipping: ["air"]), id(4))
        XCTAssertEqual(order.stop(after: id(4), 1, skipping: ["air"]), id(1))
        XCTAssertEqual(order.stop(after: id(4), -1, skipping: ["air"]), id(1))
        XCTAssertEqual(order.stop(after: id(2), 1, skipping: ["air"]), id(4))
        XCTAssertEqual(order.stop(after: id(2), -1, skipping: ["air"]), id(1))
        XCTAssertEqual(order.stop(after: id(3), 1, skipping: ["air"]), id(4))
        XCTAssertEqual(order.stop(after: id(3), -1, skipping: ["air"]), id(1))

        XCTAssertEqual(order.stop(after: id(1), 1, skipping: [nil]), id(2))
        XCTAssertEqual(order.stop(after: id(1), -1, skipping: [nil]), id(4))

        XCTAssertNil(order.stop(after: id(1), 1, skipping: ["air", "mini"]))
        XCTAssertNil(order.stop(after: id(1), -1, skipping: ["air", "mini"]))
        XCTAssertEqual(order.stop(after: id(2), 1, skipping: ["air", "mini"]), id(1))
        XCTAssertEqual(order.stop(after: id(2), -1, skipping: ["air", "mini"]), id(1))

        XCTAssertNil(order.stop(after: id(1), 1, skipping: [nil, "air", "mini"]))
        XCTAssertNil(order.stop(after: id(2), -1, skipping: [nil, "air", "mini"]))
    }

    func test_landingAfterClosing_prefersSameMachineThenUnfoldedThenFullOrder() {
        let order = WorkspaceOrder(
            [
                repo(1, on: nil, at: "/a"), repo(2, on: nil, at: "/b"),
                repo(3, on: "air", at: "/c"), repo(4, on: "air", at: "/d"),
                repo(5, on: "mini", at: "/e"),
            ],
            machines: listed("air", "mini"))

        XCTAssertEqual(order.landing(afterClosing: id(1)), id(2))
        XCTAssertEqual(order.landing(afterClosing: id(2)), id(1))
        XCTAssertEqual(order.landing(afterClosing: id(3)), id(4))
        XCTAssertEqual(order.landing(afterClosing: id(4)), id(3))
        XCTAssertEqual(order.landing(afterClosing: id(5)), id(4))
        XCTAssertEqual(order.landing(afterClosing: id(2), skipping: ["air"]), id(1))
        XCTAssertEqual(order.landing(afterClosing: id(2), skipping: ["air", "mini"]), id(1))
        XCTAssertEqual(order.landing(afterClosing: id(3), skipping: ["air"]), id(5))
        XCTAssertEqual(order.landing(afterClosing: id(3), skipping: ["air", "mini"]), id(2))
        XCTAssertEqual(order.landing(afterClosing: id(5), skipping: [nil, "air"]), id(4))
        XCTAssertEqual(order.landing(afterClosing: id(3), skipping: [nil, "air", "mini"]), id(4))
        XCTAssertEqual(order.landing(afterClosing: id(5), skipping: [nil, "air", "mini"]), id(4))

        let soloUnfolded = WorkspaceOrder(
            [repo(1, on: nil, at: "/a"), repo(2, on: "air", at: "/b"), repo(3, on: "air", at: "/c")],
            machines: listed("air"))
        XCTAssertEqual(soloUnfolded.landing(afterClosing: id(1), skipping: ["air"]), id(2))

        XCTAssertNil(WorkspaceOrder([workspace(1)]).landing(afterClosing: id(1)))
    }
}
