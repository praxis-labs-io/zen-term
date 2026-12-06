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
}
