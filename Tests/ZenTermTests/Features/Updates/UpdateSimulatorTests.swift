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

    @Test func theSimulatedNotes_readAsTheFeedTheyStandFor() {
        let isPlain: (ReleaseNote) -> Bool = { if case .plain = $0 { true } else { false } }

        for scenario in [UpdateSimulator.Scenario.offered, .offeredCritical, .offeredLong] {
            simulator.run(scenario)
            #expect(status?.release?.notes.contains(where: isPlain) == false, "\(scenario)")
        }
        #expect(status?.release?.notes.count == 6)

        simulator.run(.offeredLegacy)
        #expect(status?.release?.notes.allSatisfy(isPlain) == true)
    }

    @Test func upToDateAndCouldNotCheck_announceTheirToasts() {
        simulator.run(.upToDate)
        simulator.run(.couldNotCheck)

        #expect(toasts == [ZenUpdateDriver.upToDateNotice.title, ZenUpdateDriver.checkFailedNotice.title])
        #expect(simulator.flow.offer == nil, "neither reaches the card")
    }
}
