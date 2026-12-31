import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
struct OnboardingTests {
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
        let steps: [OnboardingNavigation.Screen] = [.workspaces, .machines, .pickers, .agents, .ready]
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
        for _ in 0..<OnboardingNavigation.Screen.ready.place {
            navigation.send(.advance)
            #expect(!navigation.prefersBackFocus)
        }
        navigation.send(.back)
        #expect(navigation.prefersBackFocus)
        navigation.send(.back)
        #expect(navigation.prefersBackFocus)
        navigation.send(.back)
        #expect(navigation.screen == .machines)
        navigation.send(.back)
        #expect(navigation.screen == .workspaces)
        #expect(!navigation.prefersBackFocus)
        navigation.send(.advance)
        #expect(!navigation.prefersBackFocus)
    }

    @Test func returnAndTheArrowsMoveBetweenSteps() throws {
        let navigation = OnboardingNavigation()
        func action(_ key: TypedKey) throws -> OnboardingNavigation.Action? { navigation.action(for: try key.event()) }
        navigation.send(.advance)
        #expect(try action(.returnKey) == .advance)
        #expect(try action(.arrowRight) == .advance)
        #expect(try action(.arrowLeft) == nil)
        #expect(try action(.space) == nil)
        #expect(try action(.escape) == nil)
        #expect(try action(.chord("\r", .command, keyCode: 36)) == nil)
        navigation.send(.advance)
        #expect(try action(.arrowLeft) == .back)
        for _ in navigation.screen.place..<OnboardingNavigation.Screen.ready.place { navigation.send(.advance) }
        #expect(try action(.returnKey) == .advance)
        #expect(try action(.arrowRight) == nil)
    }

    @Test func exitsOnce() {
        for screen in OnboardingNavigation.Screen.allCases {
            let navigation = OnboardingNavigation()
            while navigation.screen != screen { navigation.send(.advance) }
            switch screen {
            case .welcome:
                navigation.send(.dismiss)
                #expect(navigation.exit == .dismissed)
            case .ready:
                navigation.send(.advance)
                #expect(navigation.exit == .finished)
            case .workspaces, .machines, .pickers, .agents:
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
        keys.setKeymap([KeyChord(command: true, key: "t"): .command(.newTab)])
        var routed = 0
        keys.onKeyAction = { _ in routed += 1 }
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
