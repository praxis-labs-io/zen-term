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

        let first = await requests.run(9) { _ in
            ran.append(1)
            second = Task {
                server.yield(5)
                return await requests.run(9) { _ in
                    ran.append(2)
                    return 6
                }
            }
            #expect(await requests.run(8) { _ in 7 } == 7)
            var answer = answers.makeAsyncIterator()
            return await answer.next() ?? 0
        }

        #expect(first == 5)
        #expect(await second?.value == 5)
        #expect(ran == [1])
        #expect(await requests.run(9) { _ in 8 } == 8)
    }

    @Test func aPaneIsFocusedWhenARequestThatJoinedAskedForIt() async {
        let requests = PaneParentRequests<Bool>()
        let (joins, join) = AsyncStream.makeStream(of: Void.self)
        var second: Task<Bool, Never>?

        let followed = await requests.run(9) { follows in
            #expect(!follows())
            second = Task {
                join.yield()
                return await requests.run(9, following: true) { _ in false }
            }
            var joined = joins.makeAsyncIterator()
            await joined.next()
            return follows()
        }

        #expect(followed)
        #expect(await second?.value == true)
        #expect(await requests.run(9) { follows in follows() } == false)
    }
}
