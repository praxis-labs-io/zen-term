import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageDrawTurnsTests {
    private struct Failed: Error {}

    @Test func aDrawAskedForDuringAnother_startsOnceThatOneEnds_evenByFailing() async throws {
        let turns = PageDrawTurns()
        var events: [String] = []

        let second = try await withCheckedThrowingContinuation { second in
            Task {
                try? await turns.take {
                    events.append("first starts")
                    Task { second.resume(returning: Task { try await turns.take { events.append("second") } }) }
                    for _ in 0..<20 { await Task.yield() }
                    events.append("first ends")
                    throw Failed()
                }
            }
        }
        try await second.value

        #expect(events == ["first starts", "first ends", "second"])
    }
}
