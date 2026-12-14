import XCTest

@testable import TerminalKit

final class ShellSessionLedgerTests: XCTestCase {
    func test_closesWalkTheProcessTableOncePerMainQueueTurn() {
        let ledger = ShellSessionLedger()
        var walks = 0
        let walk: () -> Set<pid_t> = {
            walks += 1
            return []
        }

        for _ in 0..<8 {
            ledger.recordLeaderChildrenOncePerTurn(walk: walk)
        }
        XCTAssertEqual(walks, 1)

        let nextTurn = expectation(description: "the next main queue turn")
        DispatchQueue.main.async {
            ledger.recordLeaderChildrenOncePerTurn(walk: walk)
            XCTAssertEqual(walks, 2)
            nextTurn.fulfill()
        }
        wait(for: [nextTurn], timeout: 2)
    }
}
