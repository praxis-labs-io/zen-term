import ServerKit
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct KeptRunWaitTests {
    private static let stopped = ServerWait(terminal: "t7", ended: true, reason: "status", status: "done")
    private static let timeout = ServerWait(terminal: "t7", ended: false, reason: "timeout")

    // Plays a pane with `fronts` in front, the last one from then on. Each wait takes its seconds and `overhead`.
    private func run(
        seconds: Int, fronts: [KeptRunWait.Front], answers: [Int: ServerWait] = [:], overhead: Duration = .zero
    ) async throws -> (ending: KeptRunWait, waits: [Int]) {
        var waits: [Int] = []
        var now = ContinuousClock.now
        let ending = try await KeptRunWait.run(
            seconds: seconds, now: { now }, front: { fronts[min(waits.count, fronts.count - 1)] },
            wait: { seconds in
                defer { waits.append(seconds) }
                now += .seconds(seconds) + overhead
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

    @Test func whatIsInFrontIsTheShell_elseAProgramThatReportsOrOneThatDoesNot() throws {
        func front(shell: Bool, reports: Bool) throws -> KeptRunWait.Front {
            var fields: [String: Any] = [
                "foreground": ["pid": 52, "name": "x", "argv": [], "cwd": "/", "shell": shell]
            ]
            if reports { fields["status"] = ["state": "working", "app": "claude-code"] }
            return KeptRunWait.front(of: try ServerTerminal.fixture(fields))
        }

        #expect(try front(shell: true, reports: false) == .shell)
        #expect(try front(shell: false, reports: true) == .reporting)
        #expect(try front(shell: false, reports: false) == .unreported)
    }

    @Test func aProgramThatNeverReportedEndsTheWaitOnceItsPaneIsAtTheShell() async throws {
        let run = try await run(seconds: 600, fronts: [.unreported, .unreported, .shell])

        #expect(run.ending == .leftAtShell)
        #expect(run.waits == [1, 1, 1])
    }

    @Test func aShellSeenJustBeforeACommandSentToItStartsDoesNotEndTheWait() async throws {
        let run = try await run(seconds: 3, fronts: [.shell, .unreported])

        #expect(run.ending == .answered(Self.timeout))
    }

    @Test func anAgentThatStoppedAndExitedBetweenSlicesKeepsItsAnswer() async throws {
        let run = try await run(seconds: 600, fronts: [.unreported, .shell], answers: [1: Self.stopped])

        #expect(run.ending == .answered(Self.stopped))
    }

    @Test func anAgentThatReportsIsHeldInOneWait_soItsStopReachesTheWaitAndNotTheCallersInput() async throws {
        let run = try await run(seconds: 600, fronts: [.unreported, .reporting], answers: [1: Self.stopped])

        #expect(run.ending == .answered(Self.stopped))
        #expect(run.waits == [1, 599])
    }

    @Test func aProgramStillRunningAtTheTimeoutAnswersTimeout() async throws {
        let run = try await run(seconds: 3, fronts: [.unreported])

        #expect(run.ending == .answered(Self.timeout))
        #expect(run.waits == [1, 1, 1])
    }

    @Test func theTimeSpentBetweenSlicesCountsTowardTheTimeout() async throws {
        let run = try await run(seconds: 10, fronts: [.unreported], overhead: .seconds(1))

        #expect(run.ending == .answered(Self.timeout))
        #expect(run.waits.count == 5)
    }
}
