import TabKit
import XCTest

@testable import ZenTerm

final class WorkspaceOrderTests: XCTestCase {
    private func workspace(_ raw: Int, host: SSHHostID? = nil) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: raw), isConfigured: false, name: "Workspace \(raw)",
            folder: URL(fileURLWithPath: "/tmp/\(raw)"), firstTab: TabID(raw),
            connection: host.map { SSHConnection(host: $0) })
    }

    private func id(_ raw: Int) -> WorkspaceID { WorkspaceID(raw: raw) }

    func test_aHostsWorkspace_isNoRowAndNoStop() {
        let order = WorkspaceOrder([workspace(1), workspace(2, host: SSHHostID(alias: "devbox")), workspace(3)])

        XCTAssertEqual(order.entries, [.workspace(id(1)), .workspace(id(3))])
        XCTAssertEqual(order.navigableWorkspaces, [id(1), id(3)])
        XCTAssertEqual(order.position(of: id(3)), 1)
    }

    func test_next_fromTheLastWorkspace_wrapsToTheFirst() {
        let order = WorkspaceOrder([workspace(1), workspace(2)])

        XCTAssertEqual(order.stop(after: id(2), 1), id(1))
        XCTAssertEqual(order.stop(after: id(1), -1), id(2))
    }

    func test_fromNoWorkspace_theFirstStepLandsOnAnEnd() {
        let order = WorkspaceOrder([workspace(1), workspace(2), workspace(3)])

        XCTAssertEqual(order.stop(after: nil, 1), id(1))
        XCTAssertEqual(order.stop(after: nil, -1), id(3))
        XCTAssertEqual(order.stop(after: id(9), 1), id(1), "a host's workspace is not in the walk")
    }

    func test_theOnlyStop_hasNoNeighbour() {
        let order = WorkspaceOrder([workspace(1)])

        XCTAssertNil(order.stop(after: id(1), 1))
        XCTAssertNil(order.stop(after: id(1), 0))
    }
}
