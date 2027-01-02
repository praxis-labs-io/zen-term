import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

import struct ZenTermCore.WorkspaceOrder

@testable import ZenTerm

final class WorkspaceOrderTests: XCTestCase {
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

    private func ids(_ workspaces: [WorkspaceController]?) -> [Int]? { workspaces?.map(\.id.raw) }

    func test_aFolderKeepsItsPlace_whenItsWorkspaceClosesAndReopensUnderAnOpenWorktree() {
        var list = [repo(1, on: nil, at: "/repo"), repo(2, on: nil, at: "/other")]
        list = WorkspaceOrder.adding(worktree(3, on: nil, of: "/repo"), to: list)
        list.removeAll { $0.id == id(1) }

        XCTAssertEqual(WorkspaceOrder(list).navigableWorkspaces, [id(3), id(2)])

        list = WorkspaceOrder.adding(repo(4, on: nil, at: "/repo"), to: list)
        XCTAssertEqual(WorkspaceOrder(list).navigableWorkspaces, [id(4), id(3), id(2)])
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

    func test_aSectionTakesItsMachinesListedName_andAnUnlistedOneItsLastKnownName() {
        let gone = "id-gone-\(UUID().uuidString)"
        MachineNames.remember("pro", for: gone)
        let machines = [TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)]

        XCTAssertEqual(MachineNames.name("id-air", listed: machines), "laptop")
        XCTAssertEqual(MachineNames.name(gone, listed: machines), "pro")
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
}
