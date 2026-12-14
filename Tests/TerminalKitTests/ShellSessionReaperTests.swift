import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class ShellSessionReaperTests: XCTestCase {
    func test_drainRunsItsCompletionExactlyOnceWhenNothingIsPending() {
        let clock = ManualClock()
        let original = ShellSessionReaper.shared.expireDrain
        ShellSessionReaper.shared.expireDrain = { _ = clock.schedule(after: $0, $1) }
        defer { ShellSessionReaper.shared.expireDrain = original }
        var calls = 0

        let drained = expectation(description: "the drain's reply")
        ShellSessionReaper.shared.drain(timeout: 5) {
            calls += 1
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
        clock.advance(by: 5)

        XCTAssertEqual(calls, 1, "drain must reply exactly once")
    }
}
