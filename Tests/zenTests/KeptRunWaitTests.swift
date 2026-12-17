import ServerKit
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct KeptRunWaitTests {
    private static let stopped = ServerWait(terminal: "t7", ended: true, reason: "status", status: "done")

    private let shell = AsyncStream.makeStream(of: Void.self)
    private let server = AsyncStream.makeStream(of: ServerWait.self)

    private func waiting() -> Task<ServerWait, Error> {
        Task { [server] in
            for await answer in server.stream { return answer }
            throw ServerError.disconnected
        }
    }

    @Test func aProgramThatNeverReportedEndsTheWaitOnceItsPaneIsAtTheShell() async throws {
        shell.continuation.yield()

        let ending = try await KeptRunWait.first(of: waiting(), shellReturned: shell.stream, everReported: { false })

        #expect(ending == .leftAtShell)
        server.continuation.finish()
    }

    @Test func anAgentThatReportedKeepsItsAnswerWhenItsExitReachesTheShellFirst() async throws {
        shell.continuation.yield()

        let ending = try await KeptRunWait.first(
            of: waiting(), shellReturned: shell.stream,
            everReported: { [server] in
                server.continuation.yield(Self.stopped)
                return true
            })

        #expect(ending == .answered(Self.stopped))
    }

    @Test func aWaitAnswersWhileTheProgramStillRuns() async throws {
        server.continuation.yield(Self.stopped)

        let ending = try await KeptRunWait.first(of: waiting(), shellReturned: shell.stream, everReported: { false })

        #expect(ending == .answered(Self.stopped))
    }

    @Test func aServerThatHangsUpFailsTheWait() async {
        server.continuation.finish()

        await #expect(throws: ServerError.self) {
            try await KeptRunWait.first(of: waiting(), shellReturned: shell.stream, everReported: { false })
        }
    }
}
