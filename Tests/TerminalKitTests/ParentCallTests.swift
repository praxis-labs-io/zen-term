import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct ParentCallTests {
    private struct Unreadable: Error {}

    private let lost = ServerError.timedOut(method: "terminal.end_with_parent", seconds: 15)

    private func call(
        at address: String = "t7", failing error: Error, reading read: @escaping () throws -> Bool?
    ) async throws {
        try await ParentCall(
            address: address, endsWithParent: true, send: { throw error }, read: { try read() }
        ).run()
    }

    @Test func aLostAnswerIsSettledByTheTerminalsRecord() async throws {
        try await call(failing: lost) { true }
    }

    @Test func aLostAnswerTheRecordDoesNotShowIsUnconfirmed_sinceTheCallMayStillRun() async {
        await #expect(throws: ParentCallUnconfirmed()) { try await call(failing: lost) { false } }
        await #expect(throws: ParentCallUnconfirmed()) { try await call(failing: lost) { throw Unreadable() } }
        await #expect(throws: ParentCallUnconfirmed()) { try await call(failing: lost) { nil } }
    }

    @Test func aRefusalChangedNothing_unlessItMayBeALostLineToAnotherMachine() async throws {
        let unavailable = ServerError.refused(kind: "unavailable", message: "t3, the parent of t7, has ended")
        await #expect(throws: unavailable) { try await call(failing: unavailable) { true } }
        try await call(at: "air/t7", failing: unavailable) { true }

        let cancelled = ServerError.refused(kind: "cancelled", message: "cancelled")
        try await call(failing: cancelled) { true }
    }

    @Test @MainActor func aLabelWhoseAnswerNeverCameIsSentAgain() {
        #expect(TerminalServer.canResendLabels(after: lost))
        #expect(TerminalServer.canResendLabels(after: .disconnected))
        #expect(!TerminalServer.canResendLabels(after: .refused(kind: "not_found", message: "gone")))
    }
}
