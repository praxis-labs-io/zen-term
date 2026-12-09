import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LaunchGateTests {
    @Test func anOpenGate_startsTheLaunch() throws {
        let gate = Subprocess.LaunchGate()
        var started = false

        #expect(try gate.launch { started = true })
        #expect(started)
    }

    @Test func aClosedGate_startsNoLaunch() throws {
        let gate = Subprocess.LaunchGate()
        var started = false

        gate.close()

        #expect(try !gate.launch { started = true })
        #expect(!started)
        #expect(gate.isClosed)
    }
}
