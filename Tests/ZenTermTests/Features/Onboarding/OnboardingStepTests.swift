import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
struct OnboardingStepTests {
    private struct Left {
        weak var view: NSView?
    }

    private static func visit(_ step: any OnboardingStep) -> [Left] {
        autoreleasepool {
            let lifetime = ShowcaseLifetime(clock: ManualClock())
            let piece = step.mount(OnboardingStepContext(lifetime: lifetime, direction: .forward))
            let views = [piece.view] + piece.focusStops()
            lifetime.cancel()
            return views.map { Left(view: $0) }
        }
    }

    @Test func aFailedReadyCheckOffersRetryWhileAnEmptyCheckHasNoAgentAction() throws {
        var attempts = 0
        let ready = ReadyScreen(probe: { done in
            attempts += 1
            done(attempts == 1 ? .failed : .found([]))
        })
        ready.onStart = { _, _ in Issue.record("Retry started an agent") }
        let visit = ShowcaseLifetime(clock: ManualClock())
        defer { visit.cancel() }
        let piece = ready.mount(OnboardingStepContext(lifetime: visit, direction: .forward))
        let retry = try #require(piece.focusStops().first as? AppButton)
        retry.onTap()
        #expect(attempts == 2)
        #expect(piece.focusStops().isEmpty)
    }

    @Test(arguments: [false, true])
    func readyShortcutSectionFollowsLiveKeymap(startBound: Bool) {
        let bound = [Chord(command: true, key: "j"): ReservedChord.toggleRepoPicker]
        var config = GeneralConfig.builtIn
        config.keymap = startBound ? bound : [:]
        AppConfig.state.general = config
        let list = StepShortcutList()
        #expect(list.isHidden == !startBound)

        config.keymap = startBound ? [:] : bound
        AppConfig.state.general = config
        NotificationCenter.default.post(name: .configDidChange, object: nil)
        #expect(list.isHidden == startBound)
    }

    @Test func leavingAStepFreesItsViews() {
        let agents = AgentsScreen(
            setup: .init(read: { $1(.success(.notInstalled)) }, connect: { $2(.success(.current)) }))
        let ready = ReadyScreen(read: { $1(.success(.current)) }, probe: { $0(.found([.pi])) })
        for (step, stops) in [(PickersScreen(open: { .home }), 2), (agents, 3), (ReadyScreen(), 0), (ready, 1)]
            as [(any OnboardingStep, Int)]
        {
            for _ in 1...2 {
                let left = Self.visit(step)
                #expect(left.count == stops + 1)
                #expect(left.allSatisfy { $0.view == nil }, "\(type(of: step)) kept \(left.compactMap(\.view))")
            }
        }
    }
}
