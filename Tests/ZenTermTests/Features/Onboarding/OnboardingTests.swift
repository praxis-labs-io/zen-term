import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
struct OnboardingTests {
    @Test func claudeStartsTheServerOpensItsPageAndDelegatesTheTestsInOrder() {
        var demo = CollaborationDemo()
        #expect(!demo.showsServer && demo.command == nil)
        demo.advance()
        #expect(demo.command == "zen pane run --split down -- pnpm dev")
        demo.advance()
        #expect(demo.showsServer && !demo.showsPreview)
        demo.advance()
        #expect(demo.step == .ready)
        demo.advance()
        #expect(demo.command == "zen pane open localhost:3000 --drawer right")
        demo.advance()
        #expect(demo.showsPreview && !demo.showsHelper)
        demo.advance()
        #expect(demo.command == #"zen pane run --name tests --task "Run pnpm test" pi"#)
        demo.advance()
        #expect(demo.showsHelper && !demo.testsPassed)
        demo.advance()
        #expect(demo.testsPassed && demo.delay != nil)
        demo.advance()
        #expect(demo.command == nil && demo.delay == nil)
    }

    @Test func reducedMotionShowsTheWholeWorkspaceWithoutPendingCommands() {
        var demo = CollaborationDemo()
        demo.finish()
        #expect(demo.showsServer && demo.showsPreview && demo.showsHelper && demo.testsPassed)
        #expect(demo.command == nil && demo.delay == nil)
    }

    @Test func previewRechecksTerminalModesAfterMenuValidation() {
        var modes = (find: false, scroll: false)
        var presentations = 0
        let command = OnboardingPreviewCommand(modes: { modes }, present: { presentations += 1 })
        let item = NSMenuItem()
        for blocked in [(true, false), (false, true), (true, true)] {
            #expect(command.validateMenuItem(item))
            modes = blocked
            command.show(item)
            #expect(presentations == 0)
            #expect(!command.validateMenuItem(item))
            modes = (false, false)
        }
        command.show(item)
        #expect(presentations == 1)
    }

    @Test func visitsEveryStepAndNeverReturnsToWelcome() {
        let navigation = OnboardingNavigation()
        #expect(navigation.screen == .welcome)
        #expect(!navigation.send(.skip))
        #expect(!navigation.send(.back))
        let steps: [OnboardingNavigation.Screen] = [.workspaces, .tools, .pickers, .agents, .pages, .connect]
        for step in steps {
            #expect(navigation.send(.advance))
            #expect(navigation.screen == step)
            #expect(navigation.direction == .forward)
        }
        #expect(!navigation.send(.skip))
        for step in steps.dropLast().reversed() {
            #expect(navigation.send(.back))
            #expect(navigation.screen == step)
            #expect(navigation.direction == .backward)
        }
        #expect(!navigation.send(.back))
        #expect(navigation.screen == .workspaces)
    }

    @Test func backKeepsFocusUntilTheFirstStep() {
        let navigation = OnboardingNavigation()
        for _ in 0..<4 {
            navigation.send(.advance)
            #expect(!navigation.prefersBackFocus)
        }
        navigation.send(.back)
        #expect(navigation.prefersBackFocus)
        navigation.send(.back)
        #expect(navigation.prefersBackFocus)
        navigation.send(.back)
        #expect(navigation.screen == .workspaces)
        #expect(!navigation.prefersBackFocus)
        navigation.send(.advance)
        #expect(!navigation.prefersBackFocus)
    }

    @Test func exitsOnce() {
        for screen in OnboardingNavigation.Screen.allCases {
            let navigation = OnboardingNavigation()
            for _ in 0..<screen.rawValue { navigation.send(.advance) }
            switch screen {
            case .welcome:
                navigation.send(.dismiss)
                #expect(navigation.exit == .dismissed)
            case .connect:
                navigation.send(.advance)
                #expect(navigation.exit == .finished)
            default:
                navigation.send(.skip)
                #expect(navigation.exit == .skipped)
            }
            #expect(!navigation.send(.advance))
            #expect(!navigation.send(.back))
            #expect(!navigation.send(.dismiss))
        }
    }

    @Test func modifierReleaseInPreviewReachesEverySurfaceOnce() throws {
        for capturing in [false, true] {
            var previewIsKey = false
            let keys = KeyInterceptor(keepsLocal: { _ in previewIsKey })
            var changes: [NSEvent] = []
            keys.onModifierChange = { changes.append($0) }
            let press = try TypedKey.commandDown.event()
            let release = try TypedKey.commandUp.event()
            #expect(keys.route(press) === press)
            previewIsKey = true
            if capturing { keys.beginCapture { _ in Issue.record("Preview leaked into shortcut capture") } }
            #expect(keys.route(release) === release)
            #expect(changes == [press, release])
        }
    }

    @Test func localKeysBypassSessionChordsModesAndCapture() throws {
        let keys = KeyInterceptor(keepsLocal: { _ in true })
        keys.setKeymap([Chord(command: true, key: "t"): .newTab])
        var routed = 0
        keys.onReservedChord = { _ in routed += 1 }
        keys.onModifierChange = { _ in routed += 1 }
        keys.modeHandler = { _ in
            routed += 1
            return false
        }
        keys.onKeyToFocus = { _ in
            routed += 1
            return false
        }
        for key in [TypedKey.chord("t", .command, keyCode: 17), .arrowDown, .returnKey] {
            let event = try key.event()
            #expect(keys.route(event) === event)
        }
        keys.beginCapture { _ in routed += 1 }
        let escape = try TypedKey.escape.event()
        #expect(keys.route(escape) === escape)
        #expect(routed == 0)
    }

    @Test func cancellationRetiresTimersAndLateRegistrationsOnce() {
        let clock = ManualClock()
        let lifetime = ShowcaseLifetime(clock: clock)
        var fires = 0
        var cleanups = 0
        lifetime.onCancel(lifetime.clock.repeating(every: 1) { fires += 1 })
        lifetime.onCancel { cleanups += 1 }
        clock.advance(by: 1)
        #expect(fires == 1)
        lifetime.cancel()
        lifetime.cancel()
        lifetime.onCancel(clock.schedule(after: 1) { fires += 1 })
        clock.advance(by: 3)
        #expect(cleanups == 1)
        #expect(fires == 1)
        #expect(!clock.hasPendingWork)
    }
}
