import Foundation
import Testing
import XCTest
import ZenTermTestSupport

struct WaitUntilTests {
    @Test func returnsOnceMainQueueWorkMakesTheConditionHold() async {
        var landed = false
        DispatchQueue.main.async { landed = true }

        await waitUntil("the main queue work to land") { landed }

        #expect(landed)
    }

    @Test func recordsAnIssueNamingTheWaitWhenItTimesOut() async {
        await withKnownIssue {
            await waitUntil("a condition that never holds", timeout: .milliseconds(30)) { false }
        } matching: { issue in
            issue.comments.contains("timed out waiting for a condition that never holds")
        }
    }

    @Test func stopsAtTheEvaluationThatHeld() async {
        var evaluations = 0

        await waitUntil("the second evaluation") {
            evaluations += 1
            return evaluations == 2
        }

        #expect(evaluations == 2)
    }

    @Test func aCancelledWaitStopsPolling() async {
        var evaluations = 0
        let wait = Task { @MainActor in
            await withKnownIssue {
                await waitUntil("a condition that never holds", timeout: .seconds(30)) {
                    evaluations += 1
                    return false
                }
            }
        }
        wait.cancel()

        await wait.value

        #expect(evaluations <= 2)
    }

    @Test func awaitsAnAsyncCondition() async {
        let answers = AsyncAnswers(holdFrom: 3)

        await waitUntil("the third answer") { await answers.next() }

        #expect(await answers.asked == 3)
    }
}

final class XCTestWaitUntilTests: XCTestCase {
    func test_returnsOnceAnAsyncConditionHolds() async {
        let answers = AsyncAnswers(holdFrom: 2)

        await waitUntil("the second answer") { await answers.next() }

        let asked = await answers.asked
        XCTAssertEqual(asked, 2)
    }

    func test_failsTheTestNamingTheWaitWhenItTimesOut() async {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("timed out waiting for a condition that never holds") }
        XCTExpectFailure("the wait times out", options: options)

        await waitUntil("a condition that never holds", timeout: .milliseconds(30)) { false }
    }
}

private actor AsyncAnswers {
    private let holdFrom: Int
    private(set) var asked = 0

    init(holdFrom: Int) { self.holdFrom = holdFrom }

    func next() -> Bool {
        asked += 1
        return asked >= holdFrom
    }
}
