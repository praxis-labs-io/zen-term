import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@Suite(.leakChecked)
struct MachinePollTests {
    @Test func onlyAHelloWithoutMachineEventsNeedsAPoll() {
        #expect(MachinePoll.isNeeded(hello: ["version": "0.1"]))
        #expect(MachinePoll.isNeeded(hello: ["features": ["doc_events"]]))
        #expect(!MachinePoll.isNeeded(hello: ["features": ["doc_events", "machine_events"]]))
    }

    @Test func eachPassWaitsTheIntervalBeforeTheNext_andTheFirstFalseEndsThePoll() async {
        let slept = OSAllocatedUnfairLock<[TimeInterval]>(initialState: [])
        let passes = OSAllocatedUnfairLock(initialState: 0)
        let poll = MachinePoll(interval: 2.5, sleep: { seconds in slept.withLock { $0.append(seconds) } })

        await poll.run {
            passes.withLock { count in
                count += 1
                return count < 3
            }
        }

        #expect(passes.withLock { $0 } == 3)
        #expect(slept.withLock { $0 } == [2.5, 2.5])
    }
}
