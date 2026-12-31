import AgentSetup
import AppKit
import Testing
import ZenTermCore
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

    @Test(arguments: [true, false])
    func readyUsesTheAgentsStepProbeAndReadsTheConnectionAfterContinue(completed: Bool) throws {
        var checks: [(OnboardingReadyAgents.ProbeResult) -> Void] = []
        var connected = false
        let ready = ReadyScreen(
            read: { _, done in done(.success(connected ? .current : .notInstalled)) },
            probe: { checks.append($0) })
        ready.prepareAgents()
        let finish = try #require(checks.first)
        if completed { finish(.found([.pi])) }
        connected = true
        let visit = ShowcaseLifetime(clock: ManualClock())
        defer { visit.cancel() }
        let piece = ready.mount(OnboardingStepContext(lifetime: visit, direction: .forward))
        if !completed { finish(.found([.pi])) }
        #expect(checks.count == 1)
        #expect(piece.focusStops().count == 2)
        let lesson = try #require(piece.focusStops().last as? AppButton)
        lesson.onTap()
        #expect(checks.count == 2)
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

    @Test func theLessonStartsWithAConnectedAgentAndOtherwiseLeadsToAgents() throws {
        var installed: Set<ManagedAgent> = [.claude, .pi]
        var connected: Set<ManagedAgent> = []
        var outcomes: [String] = []
        let ready = ReadyScreen(
            read: { $1(.success(connected.contains($0) ? .current : .notInstalled)) },
            probe: { $0(.found(installed)) })
        ready.onStart = { launch, _ in
            guard case .lesson(let lesson) = launch else {
                Issue.record("The lesson started an agent in a project")
                return
            }
            outcomes.append(lesson.agent.rawValue)
        }
        ready.onConnect = { outcomes.append("connect") }
        func visit(_ act: ([AppButton]) throws -> Void) rethrows {
            let visit = ShowcaseLifetime(clock: ManualClock())
            defer { visit.cancel() }
            let piece = ready.mount(OnboardingStepContext(lifetime: visit, direction: .forward))
            try act(piece.focusStops().compactMap { $0 as? AppButton })
        }

        try visit { try #require($0.last).onTap() }
        #expect(outcomes == ["connect"])
        connected = [.pi]
        try visit { try #require($0.last).onTap() }
        #expect(outcomes == ["connect", "pi"])
        installed = [.pi]
        try visit { buttons in
            connected = []
            try #require(buttons.last).onTap()
        }
        #expect(outcomes == ["connect", "pi"], "a lesson started with an agent that is no longer connected")
        installed = []
        visit { #expect($0.isEmpty) }
    }

    @Test(arguments: [false, true])
    func readyShortcutSectionFollowsLiveKeymap(startBound: Bool) {
        let bound = [KeyChord(command: true, key: "j"): KeyAction.command(.toggleWorkspacePicker)]
        var config = LoadedConfig.builtIn
        config.keymap = startBound ? bound : [:]
        AppConfig.state.config = config
        let list = StepShortcutList()
        #expect(list.isHidden == !startBound)

        config.keymap = startBound ? [:] : bound
        AppConfig.state.config = config
        NotificationCenter.default.post(name: .configDidChange, object: nil)
        #expect(list.isHidden == startBound)
    }

    @Test func leavingAStepFreesItsViews() {
        let agents = AgentsScreen(
            setup: .init(read: { $1(.success(.notInstalled)) }, connect: { $2(.success(.current)) }))
        let ready = ReadyScreen(read: { $1(.success(.current)) }, probe: { $0(.found([.pi])) })
        for (step, stops) in [(PickersScreen(open: { .home }), 2), (agents, 3), (ReadyScreen(), 0), (ready, 2)]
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
