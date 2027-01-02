import IOKit.pwr_mgt
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct IOKitPowerAssertionsTests {
    private final class System {
        var refused: Set<String> = []
        var live: [IOPMAssertionID: String] = [:]
        private var lastID = IOPMAssertionID(0)

        func create(_ type: String) -> IOPMAssertionID? {
            guard !refused.contains(type) else { return nil }
            lastID += 1
            live[lastID] = type
            return lastID
        }
    }

    private let system = System()
    private let power: IOKitPowerAssertions

    init() {
        let system = system
        power = IOKitPowerAssertions(create: { system.create($0) }, drop: { system.live[$0] = nil })
    }

    private var live: [String] { system.live.values.sorted() }

    @Test func aRefusedMac_leavesNoDisplayAssertionBehind() {
        system.refused = [kIOPMAssertPreventUserIdleSystemSleep]

        #expect(power.hold(keepingDisplayOn: true) == .nothing)

        #expect(live.isEmpty)
    }

    @Test func aRefusedDisplay_holdsTheMacAlone_andIsAskedForAgainOnce() {
        system.refused = [kIOPMAssertPreventUserIdleDisplaySleep]
        #expect(power.hold(keepingDisplayOn: true) == .mac)
        #expect(live == [kIOPMAssertPreventUserIdleSystemSleep])

        system.refused = []
        #expect(power.hold(keepingDisplayOn: true) == .macAndDisplay)
        #expect(power.hold(keepingDisplayOn: true) == .macAndDisplay)
        #expect(live.count == 2, "a repeated hold leaked an assertion")

        #expect(power.hold(keepingDisplayOn: false) == .mac)
        #expect(live == [kIOPMAssertPreventUserIdleSystemSleep])
        power.release()
        #expect(live.isEmpty)
    }
}
