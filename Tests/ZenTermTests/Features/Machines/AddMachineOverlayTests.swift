import AppKit
import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct AddMachineOverlayTests {
    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

    private func card(
        taken: Set<String> = [], suggestions: [String] = [], onAdded: @escaping (AddedMachine) -> Void = { _ in },
        onCancel: @escaping () -> Void = {}
    ) -> AddMachineOverlay {
        AddMachineOverlay(
            suggestions: { suggestions }, taken: taken,
            makeSetup: { [cli, logins] job in
                MachineSetup(job: job, runner: cli.runner, logins: logins) {
                    MachineLogins.loginAskpass(for: $0, program: Self.zen, socketPath: "/tmp/c.sock")
                }
            },
            onAdded: onAdded, onCancel: onCancel)
    }

    private func type(_ text: String, into box: FieldBox) {
        box.setText(text)
        box.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: box.field))
    }

    private func token() -> String? {
        guard case .add(_, let token) = cli.calls.last else { return nil }
        return token
    }

    private func button(_ title: String, in view: NSView) -> AppButton? {
        if let button = view as? AppButton, button.title == title { return button }
        return view.subviews.lazy.compactMap { button(title, in: $0) }.first
    }

    @Test func anAdd_trustsTheHostKey_offersTheInstall_andRerunsWithNoSecondLogin() async throws {
        var added: AddedMachine?
        let card = card { added = $0 }
        type("me@box", into: card.targetFieldForTesting.box)
        type("box", into: card.nameFieldForTesting)
        #expect(card.primaryButtonForTesting.isEnabled)

        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        #expect(card.messageForTesting == "Reaching me@box…")
        #expect(!card.primaryButtonForTesting.isEnabled)
        let first = try #require(token())

        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask(
            "The authenticity of host 'box' can't be established.\nED25519 key fingerprint is SHA256:abcd.\n"
                + "Are you sure you want to continue connecting (yes/no/[fingerprint])?",
            sshPID: 9, token: first, hangup: ControlHangup()
        ) { answered = $0 }
        #expect(card.messageForTesting == "New ED25519 host key")
        #expect(card.primaryButtonForTesting.title == "Trust")
        card.primaryButtonForTesting.onTap()
        #expect(try answered?.get().text == "yes")

        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@box has no hc")))
        await waitUntil("the install offer") { card.confirm.card != nil }
        let install = try #require(button("Install", in: card))
        #expect(cli.calls.count == 1, "nothing installs before the yes")
        install.onTap()
        await waitUntil("the rerun") { cli.isWaiting }
        #expect(cli.calls.last == .add(MachineAdd(target: "me@box", name: "box", installs: true), token: first))
        #expect(card.messageForTesting == "Installing ZenTerm Server on me@box…")

        let box = AddedMachine(name: "box", target: "me@box", os: "linux", keepsRunningAfterLogout: false)
        cli.finish(.success(box))
        await waitUntil("the result") { card.primaryButtonForTesting.title == "Done" }
        #expect(card.messageForTesting == "Added box.")
        #expect(card.cancelButtonForTesting.isHidden)
        #expect(added == nil, "the card stays to show what the machine still needs")
        card.primaryButtonForTesting.onTap()
        #expect(added == box)
    }

    @Test func aPassword_isAnsweredFromTheCard_andCancelDeclinesTheQuestion_keepingTheCard() async throws {
        var cancelled = false
        let card = card(onCancel: { cancelled = true })
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        let token = try #require(token())

        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask("me@box's password: ", sshPID: 9, token: token, hangup: ControlHangup()) { answered = $0 }
        #expect(!card.answerFieldForTesting.isHidden)
        card.answerFieldForTesting.setText("hunter2")
        card.primaryButtonForTesting.onTap()
        #expect(try answered?.get().text == "hunter2")
        #expect(card.answerFieldForTesting.text.isEmpty)

        _ = logins.ask("me@box's password: ", sshPID: 9, token: token, hangup: ControlHangup()) { answered = $0 }
        #expect(card.messageForTesting == AddMachineDisplay.retry)
        card.cancelButtonForTesting.onTap()
        #expect(throws: ControlError.self) { try answered?.get() }
        #expect(!cancelled, "Cancel backs out of the question, not the card")

        cli.finish(.failure(MachineRefused(kind: "needs_login", message: "logging in to me@box failed")))
        await waitUntil("the failure") { card.messageForTesting?.hasPrefix("Couldn't add me@box") == true }
        #expect(card.targetFieldForTesting.field.isEditable)
    }

    @Test func aBadTarget_isFlagged_andNothingRuns() {
        let card = card(taken: ["me@box"])
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()

        #expect(cli.calls.isEmpty)
        #expect(card.messageForTesting == nil)
    }

    @Test func theTargetFieldSuggestsWhatItWasGiven() async {
        let card = card(suggestions: ["old-box", "air"])
        await waitUntil("the suggestions") { !card.targetFieldForTesting.suggestionsForTesting.suggestions.isEmpty }
        #expect(card.targetFieldForTesting.suggestionsForTesting.suggestions == ["old-box", "air"])
    }
}
