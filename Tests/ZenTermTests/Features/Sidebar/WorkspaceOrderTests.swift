import TabKit
import TerminalKit
import WorktreeKit
import XCTest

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

    private func threeMachines(hiding hidden: Set<String?>) -> WorkspaceOrder {
        WorkspaceOrder(
            [
                repo(1, on: nil, at: "/a"), repo(2, on: "air", at: "/b"), repo(3, on: "air", at: "/c"),
                repo(4, on: "mini", at: "/d"),
            ],
            machines: listed("air", "mini"), hiding: hidden)
    }

    func test_aHiddenMachinesWorkspaces_leaveTheNumbers_butStayOpen() {
        let order = threeMachines(hiding: ["air"])

        XCTAssertEqual(order.navigableWorkspaces, [id(1), id(4)])
        XCTAssertEqual(order.position(of: id(4)), 1, "a row's number counts the shown workspaces only")
        XCTAssertNil(order.position(of: id(2)))
        XCTAssertEqual(order.openWorkspaces, [id(1), id(2), id(3), id(4)])
        XCTAssertEqual(order.sections.map(\.machine), [nil, "air", "mini"])
    }

    func test_nextAndPrevious_stepOverAHiddenMachine() {
        let order = threeMachines(hiding: ["air"])

        XCTAssertEqual(order.stop(after: id(1), 1), id(4))
        XCTAssertEqual(order.stop(after: id(4), -1), id(1))
        XCTAssertEqual(order.stop(after: id(4), 1), id(1), "the wrap skips it too")
    }

    func test_anActiveWorkspaceOnAMachineHiddenSince_stepsToTheNearestShownOne() {
        let order = threeMachines(hiding: ["air"])

        XCTAssertEqual(order.stop(after: id(2), 1), id(4))
        XCTAssertEqual(order.stop(after: id(3), -1), id(1))
    }

    func test_aHiddenWorkspaceWithNoShownWorkspace_hasNoStop() {
        let order = WorkspaceOrder(
            [repo(1, on: "air", at: "/a"), repo(2, on: "air", at: "/b")], machines: listed("air"), hiding: ["air"])

        XCTAssertNil(order.stop(after: id(1), 1), "this Mac's empty section is the one shown")
    }

    func test_hidingEveryMachine_hidesNone_andAMachineThatLeft_hidesNothing() {
        XCTAssertEqual(threeMachines(hiding: [nil, "air", "mini"]).navigableWorkspaces.count, 4)
        XCTAssertEqual(threeMachines(hiding: ["studio"]).hidden, [])
    }

    func test_closingAWorkspace_landsOnTheNextShownOne_elseTheOneBefore() {
        let order = threeMachines(hiding: ["air"])

        XCTAssertEqual(order.landing(closing: id(1)), id(4))
        XCTAssertEqual(order.landing(closing: id(4)), id(1))
        XCTAssertEqual(order.landing(closing: id(2)), id(4), "a hidden workspace closing lands on a shown one")
    }

    func test_closingTheLastShownWorkspace_landsOnAHiddenOne() {
        let order = WorkspaceOrder(
            [repo(1, on: nil, at: "/a"), repo(2, on: "air", at: "/b")], machines: listed("air"), hiding: ["air"])

        XCTAssertEqual(order.landing(closing: id(1)), id(2))
    }

    func test_aWorkspaceOpeningAtAFolder_takesTheSeatOfThatFolderOnItsOwnMachineOnly() {
        let remote = repo(1, on: "air", at: "/repo")
        let other = repo(2, on: nil, at: "/other")
        let seat = WorkspaceOrder.seat(joining: "/repo", on: nil, among: [remote, other])
        let local = WorkspaceController(
            id: id(3), isConfigured: true, name: "repo", folder: URL(fileURLWithPath: "/repo"), firstTab: TabID(3),
            seat: seat)

        XCTAssertEqual(WorkspaceOrder.seat(joining: "/repo", on: "air", among: [remote, other]), remote.seat)
        XCTAssertEqual(
            WorkspaceOrder([remote, other, local]).sections[0].entries, [.workspace(id(2)), .workspace(id(3))])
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
}
