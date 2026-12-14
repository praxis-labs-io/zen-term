import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class ShellSessionReaperTests: XCTestCase {
    func test_drainRunsItsCompletionExactlyOnceWhenNothingIsPending() {
        let clock = ManualClock()
        let reaper = ShellSessionReaper(ledger: ShellSessionLedger()) { _ = clock.schedule(after: $0, $1) }
        var calls = 0

        let drained = expectation(description: "the drain's reply")
        reaper.drain(timeout: 5) {
            calls += 1
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
        clock.advance(by: 5)

        XCTAssertEqual(calls, 1, "drain must reply exactly once")
    }

    func test_quitDrainDeadlineFiresWhileTheLedgerWorkerIsBlocked() {
        let clock = ManualClock()
        let ledger = ShellSessionLedger()
        let reaper = ShellSessionReaper(ledger: ledger) { _ = clock.schedule(after: $0, $1) }
        ledger.worker.suspend()
        var calls = 0

        reaper.drainForQuit(timeout: 3) {
            XCTAssertTrue(Thread.isMainThread)
            calls += 1
        }
        clock.advance(by: 2)
        XCTAssertEqual(calls, 0)
        clock.advance(by: 1)
        XCTAssertEqual(calls, 1)

        let workerFinished = expectation(description: "the worker finished draining")
        ledger.worker.async { workerFinished.fulfill() }
        ledger.worker.resume()
        wait(for: [workerFinished], timeout: 2)
        drainMainQueue()
        XCTAssertEqual(calls, 1)
    }
}
