import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneParentRequestsTests {
    @Test func aRequestSentWhileOneIsOutGetsItsAnswer_andALaterOrAnotherPanesRunsItsOwn() async {
        let requests = PaneParentRequests<Int>()
        let (answers, server) = AsyncStream.makeStream(of: Int.self)
        var ran: [Int] = []
        var second: Task<Int, Never>?

        let first = await requests.run(9) {
            ran.append(1)
            second = Task {
                server.yield(5)
                return await requests.run(9) {
                    ran.append(2)
                    return 6
                }
            }
            #expect(await requests.run(8) { 7 } == 7)
            var answer = answers.makeAsyncIterator()
            return await answer.next() ?? 0
        }

        #expect(first == 5)
        #expect(await second?.value == 5)
        #expect(ran == [1])
        #expect(await requests.run(9) { 8 } == 8)
    }
}
