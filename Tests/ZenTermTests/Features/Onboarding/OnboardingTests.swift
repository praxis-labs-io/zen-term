import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
struct OnboardingTests {
    @Test func claudeTypesEachCommandBeforeItsEffect() throws {
        var demo = CollaborationDemo()
        let actions: [(CollaborationDemo.Step, String)] = [
            (.server, "zen pane run --split down --wait --output Ready pnpm dev"),
            (.preview, "zen pane run --name ping --wait curl localhost:3000/health"),
            (.checking, #"zen pane run --name qa --task "GET localhost:3000" pi"#),
            (.reviewing, "zen pane run --name diff -- codex review --base main"),
            (.checkingDocs, #"zen pane run --name docs --task "Check API docs" -- zen agy"#),
            (.received, #"zen pane send --pane qa --enter "Test a timeout""#),
            (.report, "zen pane read --pane qa --since-task"),
        ]
        for (effect, command) in actions {
            for _ in 0..<12 where demo.step.instruction == nil { demo.advance() }
            try #require(demo.command.isEmpty)
            for count in 1...command.count {
                demo.advance()
                #expect(demo.command == String(command.prefix(count)))
                #expect(!demo.reached(effect))
            }
            #expect((demo.delay ?? 0) > Motion.Sample.keystroke)
            demo.advance()
            #expect(demo.step == effect)
        }
    }

    @Test func piDoesNotReceiveTheFollowUpWhileClaudeIsTypingIt() throws {
        var demo = CollaborationDemo()
        for _ in 0..<500 where demo.step != .send { demo.advance() }
        try #require(demo.step == .send)
        for _ in 0..<10 { demo.advance() }
        try #require(demo.step == .send && !demo.command.isEmpty)
        #expect(demo.history == "Antigravity is checking the docs…")
        #expect(demo.jobs.first?.summary == "Pi · API check")
        for _ in 0..<50 where demo.step == .send { demo.advance() }
        #expect(demo.step == .received && demo.history == "To Pi (qa): Test a timeout")
    }

    @Test func piChecksTheLiveAppThenAnswersTheTimeoutQuestionWithAReport() throws {
        var demo = CollaborationDemo()
        func reach(_ step: CollaborationDemo.Step) throws {
            for _ in 0..<300 where !demo.reached(step) { demo.advance() }
            try #require(demo.step == step)
        }
        try reach(.checking)
        #expect(demo.showsServer && !demo.showsPreview && demo.showsHelper)
        #expect(demo.jobs.map(\.program) == [.pi])
        try reach(.reviewing)
        #expect(demo.jobs.map(\.program) == [.pi, .codex])
        try reach(.checkingDocs)
        #expect(demo.jobs.map(\.program) == [.pi, .codex, .agy])
        try reach(.received)
        #expect(demo.history == "To Pi (qa): Test a timeout")
        #expect(demo.jobs.first?.summary == "Pi · Timeout")
        #expect(demo.jobs.map(\.done) == [false, true, false])
        try reach(.passed)
        #expect(demo.jobs.map(\.done) == [true, true, false])
        try reach(.reply)
        #expect(demo.history == "From Pi: Both checks complete.")
        #expect(demo.showsServer && !demo.showsReport)
        try reach(.read)
        #expect(demo.showsServer && !demo.showsReport)
        try reach(.report)
        #expect(demo.showsHelper && demo.showsReport && !demo.showsServer)
        try reach(.finished)
        #expect(demo.delay == nil && demo.jobs.allSatisfy(\.done))
        var reduced = CollaborationDemo()
        reduced.finish()
        #expect(!reduced.showsPreview && reduced.showsReport && reduced.showsHelper && !reduced.showsServer)
        #expect(reduced.command == demo.command && reduced.jobs == demo.jobs && reduced.delay == nil)
    }

    @Test func quotedTasksWrapAsAUnitBeforeTypingAndNeverJumpBack() {
        var demo = CollaborationDemo()
        for _ in 0..<500 where demo.delay != nil {
            demo.advance()
            guard let command = demo.step.instruction else { continue }
            let rows = demo.inputRows(columns: 44)
            #expect(rows.joined(separator: " ") == CollaborationDemo.prompt + demo.command)
            #expect(rows.allSatisfy { $0.count < 44 })
            if command == demo.command && command.contains("\"") {
                #expect(rows.contains { $0.filter { $0 == "\"" }.count == 2 })
            }
        }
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
