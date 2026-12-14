import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
final class UpdateSimulatorTests {
    private var toasts: [String] = []
    private var simulator: UpdateSimulator!

    init() {
        simulator = UpdateSimulator(clock: ManualClock()) { [unowned self] in toasts.append($0.title) }
    }

    isolated deinit {
        simulator.run(.clear)
    }

    private var status: AppUpdate.Status? { simulator.appUpdate.status }

    @Test func theOfferVariants_carryTheirReleases() {
        simulator.run(.offeredCritical)
        #expect(status?.release?.isCritical == true)

        simulator.run(.offeredNoBullets)
        #expect(status?.release?.notes == [])
    }

    @Test func upToDateAndCouldNotCheck_announceTheirToasts() {
        simulator.run(.upToDate)
        simulator.run(.couldNotCheck)

        #expect(toasts == [ZenUpdateDriver.upToDateNotice.title, ZenUpdateDriver.checkFailedNotice.title])
        #expect(simulator.flow.offer == nil, "neither reaches the card")
    }
}
