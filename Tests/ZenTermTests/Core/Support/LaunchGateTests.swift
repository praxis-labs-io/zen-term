import Dispatch
import Testing
import WorktreeKit
import ZenTermTestSupport
import os

@testable import ZenTerm

@Suite(.leakChecked)
struct LaunchGateTests {
    @Test func anOpenGate_startsTheLaunch_andKeepsIt() throws {
        let gate = Subprocess.LaunchGate()
        var started = false
        var stopped = false

        #expect(try gate.launch({ started = true }, stop: { stopped = true }))
        #expect(started)
        #expect(!stopped)
    }

    @Test func aClosedGate_startsNoLaunch() throws {
        let gate = Subprocess.LaunchGate()
        var started = false

        gate.close()

        #expect(try !gate.launch({ started = true }, stop: {}))
        #expect(!started)
        #expect(gate.isClosed)
    }

    @Test func closingDuringASpawn_returnsAtOnce_andTheSpawnStopsItsChild() async {
        let gate = Subprocess.LaunchGate()
        let spawning = OSAllocatedUnfairLock(initialState: false)
        let spawnHeld = DispatchSemaphore(value: 0)
        let spawned = OSAllocatedUnfairLock(initialState: false)
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let kept = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        DispatchQueue.global().async {
            let launched = try? gate.launch(
                {
                    spawning.withLock { $0 = true }
                    _ = spawnHeld.wait(timeout: .now() + 2)
                    spawned.withLock { $0 = true }
                },
                stop: { stopped.withLock { $0 = true } })
            kept.withLock { $0 = launched }
        }
        await waitUntil("the spawn to start") { spawning.withLock { $0 } }

        gate.close()
        let closedBeforeTheSpawnReturned = !spawned.withLock { $0 }
        spawnHeld.signal()
        await waitUntil("the overtaken launch to finish") { kept.withLock { $0 } != nil }

        #expect(closedBeforeTheSpawnReturned, "close() waited on the spawn in flight")
        #expect(stopped.withLock { $0 }, "a launch that close() overtook kept its child")
        #expect(kept.withLock { $0 } == false)
    }
}
