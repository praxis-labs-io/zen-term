import AgentSetup
import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .scopedAppConfig)
struct AgentOptInRowTests {
    private final class Parent: NSResponder {
        var keys = 0
        override func keyDown(with event: NSEvent) { keys += 1 }
    }

    private static func optIn(
        _ state: Result<AgentSetupState, AgentSetupError>,
        connecting outcome: Result<AgentSetupState, AgentSetupError> = .success(.current)
    ) -> AgentOptIn {
        let optIn = AgentOptIn(setup: .init(read: { $1(state) }, connect: { $2(outcome) }))
        optIn.begin {}
        return optIn
    }

    @Test func theRowTurnsItsAgentOnAndLeavesTheArrowsToTheStep() throws {
        let optIn = Self.optIn(.success(.notInstalled))
        let row = AgentOptInRow(agent: .claude, optIn: optIn)
        let parent = Parent()
        row.nextResponder = parent
        row.keyDown(with: try TypedKey.returnKey.event())
        #expect(optIn.isSelected(.claude))
        row.keyDown(with: try TypedKey.space.event())
        #expect(!optIn.isSelected(.claude))
        #expect(parent.keys == 0)
        row.keyDown(with: try TypedKey.arrowLeft.event())
        row.keyDown(with: try TypedKey.arrowRight.event())
        #expect(parent.keys == 2)
    }

    @Test func anAgentAlreadyConnectedSaysSoAndTakesNoFocus() {
        let row = AgentOptInRow(agent: .pi, optIn: Self.optIn(.success(.current)))
        #expect(row.content.note == "Connected")
        #expect(row.warning == nil)
        #expect(!row.acceptsFirstResponder)
    }

    @Test(arguments: [
        (AgentSetupState.current, "Connected"), (.outdated, "Needs Update"), (.edited, "Edited"),
        (.newer, "Newer Version"), (.conflict, "Conflict"),
    ])
    func onlyACurrentSetupIsCalledConnected(state: AgentSetupState, word: String) {
        let optIn = Self.optIn(.success(.notInstalled), connecting: .success(state))
        optIn.select(.pi, true)
        optIn.handle(.advance) { _ in }
        for (row, isWarned) in [
            (AgentOptInRow(agent: .pi, optIn: Self.optIn(.success(state))), false),
            (AgentOptInRow(agent: .pi, optIn: optIn), state != .current),
        ] {
            #expect(row.content.note == word)
            #expect((row.warning != nil) == isWarned)
            #expect(row.accessibilityRole() == .staticText)
            #expect(row.accessibilitySubrole() == nil)
            #expect(row.accessibilityLabel() == "Pi, \(word)")
            #expect(row.accessibilityValue() == nil)
            #expect(row.accessibilityHelp() == (row.warning ?? row.content.subtitle))
            #expect(row.accessibilityHelp()?.isEmpty == false)
        }
    }

    @Test func aRowWithASwitchSpeaksAsOne() {
        let optIn = Self.optIn(.success(.notInstalled))
        let row = AgentOptInRow(agent: .claude, optIn: optIn)
        #expect(row.accessibilityRole() == .checkBox)
        #expect(row.accessibilitySubrole() == .switch)
        #expect(row.accessibilityLabel() == "Connect Claude Code")
        #expect(row.accessibilityValue() as? Bool == false)
        #expect(row.accessibilityPerformPress())
        row.update()
        #expect(row.accessibilityValue() as? Bool == true)
    }

    @Test func aSetupStillBeingReadIsNotASwitchThatIsOff() {
        let row = AgentOptInRow(
            agent: .claude, optIn: AgentOptIn(setup: .init(read: { _, _ in }, connect: { _, _, _ in })))
        #expect(row.accessibilityRole() == .staticText)
        #expect(row.accessibilityLabel() == "Claude Code")
        #expect(row.accessibilityValue() == nil)
    }

    @Test func aFailureSaysWhyAndCanBeTurnedOff() throws {
        let optIn = Self.optIn(
            .success(.notInstalled), connecting: .failure(AgentSetupError(message: "Couldn't write settings.json")))
        optIn.select(.claude, true)
        optIn.handle(.advance) { _ in Issue.record("moved on past a failure") }
        let row = AgentOptInRow(agent: .claude, optIn: optIn)
        #expect(row.warning == "Couldn't write settings.json")
        #expect((row.footnote as? FormErrorLabel)?.stringValue == row.warning)
        #expect(row.accessibilityHelp() == row.warning)
        #expect(row.acceptsFirstResponder)
        row.keyDown(with: try TypedKey.space.event())
        #expect(!optIn.isSelected(.claude))
        #expect(optIn.advance == .proceed)
        row.update()
        #expect(row.footnote == nil)
    }

    @Test func anUnreadableSetupTakesNoFocus() {
        let row = AgentOptInRow(
            agent: .claude, optIn: Self.optIn(.failure(AgentSetupError(message: "Couldn't read settings.json"))))
        #expect(row.warning == "Couldn't read settings.json")
        #expect(row.accessibilityHelp() == row.warning)
        #expect(row.accessibilityRole() == .staticText)
        #expect(!row.acceptsFirstResponder)
    }
}
