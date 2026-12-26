import AppKit
import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion)
struct MachineSetupOverlayTests {
    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

    private func card(
        taken: Set<String> = [], suggestions: [String] = [], running job: MachineSetup.Job? = nil,
        onAdded: @escaping (AddedMachine) -> Void = { _ in }, onCancel: @escaping () -> Void = {}
    ) -> MachineSetupOverlay {
        MachineSetupOverlay(
            purpose: job.map { .run($0) } ?? .add(taken: taken) { suggestions },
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
        let card = card(onAdded: { added = $0 })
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
        card.pressReturnForTesting()
        #expect(answered == nil, "Return never says yes to ssh")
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

    @Test func aPassword_isAnsweredFromTheCard_andCancelStopsTheAdd_andClosesTheCard() async throws {
        var cancelled = false
        cli.existing = ["c1"]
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
        #expect(card.messageForTesting == MachineSetupDisplay.retry)
        #expect(card.cancelButtonForTesting.isEnabled)
        card.cancelButtonForTesting.onTap()

        #expect(throws: ControlError.self) { try answered?.get() }
        #expect(cancelled, "Cancel ends the add and closes the card")
        #expect(cli.deadlines.first?.isCancelled == true, "the CLI and its ssh are stopped")
        #expect(cli.abandoned == [.init(target: "me@box", existing: ["c1"])], "an add the server finishes is removed")
        #expect(!logins.ask("Password: ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in })
        cli.finish(.failure(CancellationError()))
    }

    @Test func anArrow_skipsAButtonThatIsDisabledOrGone() {
        let cancel = AppButton(title: "Cancel", variant: .secondary)
        let add = AppButton(title: "Add", variant: .primary)
        for button in [cancel, add] { button.isKeyboardFocusable = true }
        #expect(MachineSetupOverlay.canMove(to: add, in: [cancel, add]))
        #expect(!MachineSetupOverlay.canMove(to: cancel, in: [add]))

        add.isEnabled = false

        #expect(!MachineSetupOverlay.canMove(to: add, in: [cancel, add]))
    }

    @Test func aClickBesideTheCardDuringAConnect_stopsItAsCancelDoes() async throws {
        var cancelled = false
        let card = card(onCancel: { cancelled = true })
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }

        card.dismiss()

        #expect(cancelled)
        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned.map(\.target) == ["me@box"])
        cli.finish(.failure(CancellationError()))
    }

    @Test func aCardTakenDownByTheWindowDuringAConnect_stopsIt() async throws {
        let card = card()
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }

        card.viewDidMoveToWindow()

        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned.map(\.target) == ["me@box"])
        cli.finish(.failure(CancellationError()))
    }

    @Test func aClickBesideTheCardDuringAnInstall_keepsIt() async throws {
        var cancelled = false
        let card = card(onCancel: { cancelled = true })
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@box has no hc")))
        await waitUntil("the install offer") { card.confirm.card != nil }
        try #require(button("Install", in: card)).onTap()
        await waitUntil("the install to run") { cli.isWaiting }

        card.dismiss()
        card.viewDidMoveToWindow()

        #expect(!cancelled)
        #expect(cli.deadlines.last?.isCancelled == false)
        cli.finish(.failure(CancellationError()))
    }

    @Test func escDuringAConnect_stopsItToo() async throws {
        var cancelled = false
        let card = card(onCancel: { cancelled = true })
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }

        card.cancel()

        #expect(cancelled)
        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned.map(\.target) == ["me@box"])
        cli.finish(.failure(CancellationError()))
    }

    @Test func anInstall_holdsTheCard_untilItEnds() async throws {
        var cancelled = false
        var added: AddedMachine?
        let card = card(onAdded: { added = $0 }, onCancel: { cancelled = true })
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@box has no hc")))
        await waitUntil("the install offer") { card.confirm.card != nil }
        try #require(button("Install", in: card)).onTap()
        await waitUntil("the install to run") { cli.isWaiting }

        #expect(!card.cancelButtonForTesting.isEnabled)
        card.cancel()
        card.cancelButtonForTesting.onTap()

        #expect(!cancelled, "an install cannot be stopped mid-copy")
        #expect(cli.deadlines.last?.isCancelled == false)
        #expect(cli.abandoned.isEmpty)
        cli.finish(.success(AddedMachine(name: "box", target: "me@box")))
        await waitUntil("the add to end") { added != nil }
    }

    private func texts(in view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { texts(in: $0) }
    }

    @Test func aRetryAfterADeclinedInstall_addsWhatTheFieldsNowSay_andInstallsThere() async throws {
        let card = card()
        type("me@old", into: card.targetFieldForTesting.box)
        type("old", into: card.nameFieldForTesting)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@old has no hc")))
        await waitUntil("the install offer") { card.confirm.card != nil }
        let offer = try #require(card.confirm.card)
        try #require(button("Cancel", in: offer)).onTap()
        await waitUntil("the offer to close") { !card.confirm.isShowing }

        type("me@new", into: card.targetFieldForTesting.box)
        type("new", into: card.nameFieldForTesting)
        card.primaryButtonForTesting.onTap()
        await waitUntil("the retry to run") { cli.isWaiting }
        #expect(cli.calls.last == .add(MachineAdd(target: "me@new", name: "new", installs: false), token: token()))

        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@new has no hc")))
        await waitUntil("the install offer") { card.confirm.card != nil }
        let secondOffer = try #require(card.confirm.card)
        #expect(texts(in: secondOffer).contains { $0.hasPrefix("me@new has no ZenTerm Server.") })
        try #require(button("Install", in: card)).onTap()
        await waitUntil("the install to run") { cli.isWaiting }
        #expect(cli.calls.last == .add(MachineAdd(target: "me@new", name: "new", installs: true), token: token()))
        cli.finish(.success(AddedMachine(name: "new", target: "me@new")))
    }

    @Test func aQuestionThatEnds_takesItsUnsentAnswerWithIt() async throws {
        let card = card()
        type("me@box", into: card.targetFieldForTesting.box)
        card.primaryButtonForTesting.onTap()
        await waitUntil("add to run") { cli.isWaiting }
        let token = try #require(token())

        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask("Enter passphrase for key '/k/id': ", sshPID: 9, token: token, hangup: ControlHangup()) {
            answered = $0
        }
        card.answerFieldForTesting.setText("half-typed")

        _ = logins.ask("me@box's password: ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in }
        #expect(throws: ControlError.self) { try answered?.get() }
        #expect(card.answerFieldForTesting.text.isEmpty, "the next question opens empty")
        cli.finish(.failure(MachineRefused(kind: "needs_login", message: "logging in to me@box failed")))
        await waitUntil("the failure") { card.messageForTesting?.hasPrefix("Couldn't add me@box") == true }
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
        #expect(card.targetFieldForTesting.suggestionsForTesting.suggestions.map(\.text) == ["old-box", "air"])
    }

    @Test func thePalettesLogIn_startsAsTheCardOpens_andAsksSSHsQuestionInIt() async throws {
        var closed = false
        let card = card(running: .logIn(machine: "air"), onCancel: { closed = true })
        await waitUntil("login to run") { cli.isWaiting }
        guard case .change(.logIn(let askpass?), "air") = cli.calls.last else {
            Issue.record("\(cli.calls)")
            return
        }
        #expect(card.messageForTesting == "Logging in to air…")
        let token = try #require(askpass.environment[ControlEndpoint.askpassTokenKey])

        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask("Enter passphrase for key '/k/id': ", sshPID: 9, token: token, hangup: ControlHangup()) {
            answered = $0
        }
        #expect(!card.answerFieldForTesting.isHidden)
        card.cancel()

        #expect(throws: ControlError.self) { try answered?.get() }
        #expect(closed, "Esc ends the login and closes the card")
        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned.isEmpty, "a login adds nothing to remove")
        cli.finish(.failure(CancellationError()))
    }
}
