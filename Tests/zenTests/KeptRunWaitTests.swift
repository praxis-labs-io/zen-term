import ServerKit
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct KeptRunWaitTests {
    private static let stopped = ServerWait(terminal: "t7", ended: true, reason: "status", status: "done")
    private static let timeout = ServerWait(terminal: "t7", ended: false, reason: "timeout")

    // Plays a pane whose shell comes to the front before wait `shellAt`, and whose waits answer as `answers` says.
    private func run(
        seconds: Int, shellAt: Int = .max, answers: [Int: ServerWait] = [:]
    ) async throws -> (ending: KeptRunWait, waits: [Int]) {
        var waits: [Int] = []
        let ending = try await KeptRunWait.run(
            seconds: seconds, isAtShell: { waits.count >= shellAt },
            wait: { seconds in
                defer { waits.append(seconds) }
                return answers[waits.count] ?? Self.timeout
            })
        return (ending, waits)
    }

    @Test func onlyAKeptRunsPaneEndsAtItsShell_andNotAWaitForText() throws {
        let kept = try ServerTerminal.fixture(["labels": [ServerLabel.kept: "true"]])
        let plain = try ServerTerminal.fixture(["labels": ["zen.pane": "34"]])

        #expect(KeptRunWait.ends(kept, output: nil))
        #expect(!KeptRunWait.ends(kept, output: "ready"))
        #expect(!KeptRunWait.ends(plain, output: nil))
    }

    @Test func aProgramThatNeverReportedEndsTheWaitOnceItsPaneIsAtTheShell() async throws {
        let run = try await run(seconds: 600, shellAt: 2)

        #expect(run.ending == .leftAtShell)
        #expect(run.waits == [1, 1, 0])
    }

    @Test func anAgentThatStoppedAndExitedBetweenSlicesKeepsItsAnswer() async throws {
        let run = try await run(seconds: 600, shellAt: 1, answers: [1: Self.stopped])

        #expect(run.ending == .answered(Self.stopped))
    }

    @Test func aProgramStillRunningAtTheTimeoutAnswersTimeout() async throws {
        let run = try await run(seconds: 3)

        #expect(run.ending == .answered(Self.timeout))
        #expect(run.waits == [1, 1, 1])
    }
}
