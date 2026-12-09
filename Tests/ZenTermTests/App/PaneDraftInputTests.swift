import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class PaneDraftInputTests {
    private let agents = AgentRoster()
    private let agentStates = AgentStateTracker(clock: ManualClock())
    private let drafts = PaneDrafts()
    private let clock = ManualClock()
    private let surface = SurfaceID(raw: 1)
    private let view = RecordingSurface.ResizingView()
    private var delivered: [(text: String, overDraft: Bool)] = []

    init() {
        drafts.clock = clock
    }

    private var input: PaneDraftInput { PaneDraftInput(agents: agents, agentStates: agentStates) }

    private func runClaude(_ state: TerminalProgramStatus.State) {
        agents.identify(surface, name: "claude", source: .launch)
        agentStates.noteStatus(TerminalProgramStatus(state: state, app: "claude-code"), of: surface)
    }

    private func press(_ keys: TypedKey...) throws {
        for key in keys {
            drafts.typed(input.keyEdit(try key.event(), into: surface, view: view), into: surface)
        }
    }

    private func paste() {
        drafts.typed(input.pasteEdit(into: surface), into: surface)
    }

    private func queue(_ text: String, settingTheDraftAside: Bool = true) {
        drafts.queue(
            surface,
            PaneDrafts.Message(
                isTask: false, setsDraftAside: { settingTheDraftAside }, isBlocked: { false },
                deliver: { [unowned self] in delivered.append((text, $0)) }, drop: { _ in }))
    }

    @Test func thePersonsOwnStashEndsTheDraft_soTheSendNeverSetsItAsideAgain() throws {
        runClaude(.idle)
        try press(.character("m"), .character("e"))
        queue("go")

        try press(.controlS)
        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered.map(\.text) == ["go"])
        #expect(delivered.map(\.overDraft) == [false], "its submit brings the person's stash back")
    }

    @Test func controlSIsNoStashOnceTheAgentHasExited() throws {
        runClaude(.idle)
        agents.markExited(surface, message: "exited")

        #expect(input.keyEdit(try TypedKey.controlS.event(), into: surface, view: view) == .none)
    }

    @Test func aReturnThatConfirmsAnInputMethodsTextSendsNothing() throws {
        runClaude(.idle)
        try press(.character("x"))
        queue("go", settingTheDraftAside: false)

        view.markedText = "にほん"
        try press(.returnKey)
        view.markedText = ""
        clock.advance(by: 3600)
        #expect(delivered.isEmpty, "the Return confirmed the composition")

        try press(.returnKey)
        clock.advance(by: 0)
        #expect(delivered.map(\.text) == ["go"])
    }

    @Test func keysThatAnswerABlockedAgentStartNoDraft() throws {
        runClaude(.blocked(.permission))
        try press(.arrowDown, .tab, .character("1"))
        runClaude(.working)
        queue("go")

        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered.map(\.text) == ["go"])
    }

    @Test func aPasteIntoThePaneIsADraft() {
        runClaude(.idle)
        paste()
        queue("go")

        clock.advance(by: 3600)

        #expect(delivered.map(\.text) == ["go"])
        #expect(delivered.map(\.overDraft) == [true], "the message sets the pasted draft aside")
    }

    @Test func aPasteThatAnswersABlockedAgentStartsNoDraft() {
        runClaude(.blocked(.question))
        paste()
        runClaude(.working)
        queue("go")

        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered.map(\.text) == ["go"])
        #expect(delivered.map(\.overDraft) == [false])
    }
}
