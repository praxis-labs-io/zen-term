import Foundation
import Testing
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
}
