import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct MachineFormOverlayTests {
    private final class Fake {
        var changes: [MachineChange] = []
        var names: [String] = []
        var hold: CheckedContinuation<Void, Never>?
        var holds = false
        var refusal: Error?
        var reconnects = 0
        var reconnected: (@MainActor (Error?) -> Void)?
        var outcomes: [String] = []
        var cancels = 0
        var listed: TerminalKit.Machine?
        var bundledBuild: String?
        var loggedIn: [String] = []
        let clock = ManualClock()
    }

    private struct Refusal: LocalizedError {
        var errorDescription: String? { "the password was wrong" }
    }

    private let air = TerminalKit.Machine(
        id: "c1", name: "air", state: .connected, target: "drew@air.local", build: "abc")
    private let lockedAir = TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "drew@air.local")

    private func form(_ fake: Fake, machine: TerminalKit.Machine? = nil) -> MachineFormOverlay {
        MachineFormOverlay(
            machine: machine ?? air,
            actions: MachineFormOverlay.Actions(
                change: { change, name in
                    fake.changes.append(change)
                    fake.names.append(name)
                    if fake.holds { await withCheckedContinuation { fake.hold = $0 } }
                    if let refusal = fake.refusal { throw refusal }
                },
                reconnect: { name, ended in
                    fake.reconnects += 1
                    fake.names.append(name)
                    fake.reconnected = ended
                },
                bundledBuild: { fake.bundledBuild }, setup: MachineSetup.neverRuns),
            lookUp: { _ in fake.listed },
            logIn: { fake.loggedIn.append($0.name) },
            onDone: { outcome in
                switch outcome {
                case .renamed(let name): fake.outcomes.append("renamed \(name)")
                case .removed: fake.outcomes.append("removed")
                }
            },
            onCancel: { fake.cancels += 1 },
            onDismiss: {}, clock: fake.clock)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(_ title: String, in view: NSView) throws -> AppButton {
        try #require(descendants(of: view).compactMap { $0 as? AppButton }.first { $0.title == title })
    }

    private func nameField(in view: NSView) throws -> FieldBox {
        try #require(descendants(of: view).compactMap { $0 as? FieldBox }.last)
    }

    private func line(of form: MachineFormOverlay) -> String? { form.connectionForTesting.line }

    private func action(of form: MachineFormOverlay) -> AppButton { form.connectionForTesting.action }

    @Test func updateIsOffered_whenTheMachineNeedsIt_orItsBuildDiffersFromThisMacs() {
        func offers(_ state: TerminalKit.Machine.State, build: String?, bundled: String?) -> Bool {
            MachineFormOverlay.offersUpdate(
                TerminalKit.Machine(id: "c1", name: "air", state: state, build: build), bundledBuild: bundled)
        }

        #expect(offers(.needsUpdate, build: nil, bundled: nil))
        #expect(offers(.connected, build: "old", bundled: "new"))
        #expect(!offers(.connected, build: "new", bundled: "new"))
        #expect(!offers(.connected, build: nil, bundled: "new"), "a machine that names no build is not offered one")
        #expect(!offers(.connected, build: "old", bundled: nil))
    }

    @Test func theOneAction_turnsToUpdate_onceThisMacsBuildIsKnownToDiffer() async throws {
        let fake = Fake()
        fake.bundledBuild = "def"
        let overlay = form(fake)
        #expect(action(of: overlay).title == "Reconnect")

        await waitUntil("Update to take the action") { action(of: overlay).title == "Update" }
        #expect(line(of: overlay) == "Its server differs from this Mac's. Updating keeps its programs running.")

        fake.listed = TerminalKit.Machine(
            id: "c1", name: "air", state: .connected, target: "drew@air.local", build: "def")
        NotificationCenter.default.post(name: .machinesDidChange, object: nil)

        #expect(action(of: overlay).title == "Reconnect", "the machine now runs this Mac's build")
        #expect(line(of: overlay) == "Its server matches this Mac's.")
    }

    @Test func removeConfirms_withItsConsequence() {
        let prompt = MachineFormOverlay.removePrompt(named: "air")

        #expect(prompt.title == "Remove air")
        guard case .message(let body) = prompt.body else {
            Issue.record("not a message")
            return
        }
        #expect(body == "air's workspaces leave this Mac's sidebar. Its programs keep running there.")
        #expect(prompt.confirmLabel == "Remove")
    }

    @Test func savingANewName_renamesThroughTheCLI_thenReturns() async throws {
        let fake = Fake()
        let overlay = form(fake)
        try nameField(in: overlay).setText("laptop")

        try button("Save", in: overlay).onTap()
        await waitUntil("the rename to finish") { !fake.outcomes.isEmpty }

        #expect(fake.changes == [.rename(to: "laptop")])
        #expect(fake.outcomes == ["renamed laptop"])
    }

    @Test func savingTheSameName_changesNothing_andBacksOut() throws {
        let fake = Fake()
        let overlay = form(fake)

        try button("Save", in: overlay).onTap()

        #expect(fake.changes.isEmpty)
        #expect(fake.cancels == 1)
    }

    @Test func logIn_handsTheMachineToTheSetupCard_andRunsNothingHere() {
        let fake = Fake()
        fake.listed = lockedAir
        let overlay = form(fake, machine: lockedAir)
        let logIn = action(of: overlay)
        #expect(logIn.title == "Log In")
        #expect(line(of: overlay) == "Log in to reach its workspaces.")

        logIn.onTap()

        #expect(fake.loggedIn == ["air"])
        #expect(fake.changes.isEmpty, "ssh's questions need the setup card")
    }

    @Test func logIn_withAnUnsavedName_asksBeforeTheSetupCardTakesTheFormsPlace() async throws {
        let fake = Fake()
        fake.listed = lockedAir
        let overlay = form(fake, machine: lockedAir)
        try nameField(in: overlay).setText("work-laptop")
        #expect(overlay.hasUnsavedChanges)

        action(of: overlay).onTap()

        #expect(fake.loggedIn.isEmpty, "the typed name is not dropped unasked")
        #expect(overlay.confirm.isShowing)
        try button("Discard Changes", in: overlay).onTap()
        await waitUntil("the hand-off") { fake.loggedIn == ["air"] }
    }

    @Test func logIn_afterTheConfirm_handsOverTheMachineAsItIsThen_orLeavesIfItWasRemoved() async throws {
        let fake = Fake()
        fake.listed = lockedAir
        let overlay = form(fake, machine: lockedAir)
        try nameField(in: overlay).setText("work-laptop")
        action(of: overlay).onTap()
        fake.listed = TerminalKit.Machine(id: "c1", name: "laptop", state: .needsLogin, target: "drew@air.local")
        try button("Discard Changes", in: overlay).onTap()
        await waitUntil("the hand-off") { !fake.loggedIn.isEmpty }
        #expect(fake.loggedIn == ["laptop"], "another window renamed it while the confirm was open")

        let gone = Fake()
        gone.listed = lockedAir
        let other = form(gone, machine: lockedAir)
        try nameField(in: other).setText("work-laptop")
        action(of: other).onTap()
        gone.listed = nil
        try button("Discard Changes", in: other).onTap()
        await waitUntil("the form to leave") { gone.cancels == 1 }
        #expect(gone.loggedIn.isEmpty)
    }

    @Test func aFailureLine_staysWhenTheStateEventAfterItAgrees() throws {
        let fake = Fake()
        let state = { (state: TerminalKit.Machine.State) in
            fake.listed = TerminalKit.Machine(id: "c1", name: "air", state: state, target: "drew@air.local")
            NotificationCenter.default.post(name: .machinesDidChange, object: nil)
        }
        let overlay = form(
            fake,
            machine: TerminalKit.Machine(
                id: "c1", name: "air", state: .unreachable, target: "drew@air.local"))
        action(of: overlay).onTap()
        state(.connecting)
        fake.reconnected?(Refusal())
        let failure = "Couldn't reconnect to air: the password was wrong"
        try #require(line(of: overlay) == failure)

        state(.unreachable)

        #expect(overlay.connectionForTesting.word == "Not Connected")
        #expect(line(of: overlay) == failure, "the event that confirms the failed dial keeps its reason")
    }

    @Test func aResult_givesWayToTheRestingLine_onceItHasLingered() {
        let fake = Fake()
        let overlay = form(fake)
        let resting = line(of: overlay)
        action(of: overlay).onTap()
        fake.reconnected?(nil)
        #expect(line(of: overlay) == "Reconnected.")

        fake.clock.advance(by: Motion.Linger.notice - 0.01)
        #expect(line(of: overlay) == "Reconnected.")
        fake.clock.advance(by: 0.02)

        #expect(line(of: overlay) == resting)
    }

    @Test func aFailureLine_givesWayOnceTheMachinesStateMovesOn() throws {
        let fake = Fake()
        let down = TerminalKit.Machine(id: "c1", name: "air", state: .unreachable, target: "drew@air.local")
        let overlay = form(fake, machine: down)
        action(of: overlay).onTap()
        fake.reconnected?(Refusal())
        try #require(line(of: overlay) == "Couldn't reconnect to air: the password was wrong")

        fake.listed = air
        NotificationCenter.default.post(name: .machinesDidChange, object: nil)

        #expect(overlay.connectionForTesting.word == "Connected")
        #expect(line(of: overlay) != "Couldn't reconnect to air: the password was wrong")
        #expect(overlay.connectionForTesting.lineTone == .muted)
    }

    @Test func tabbing_walksPastAnActionThatCannotBePressed() {
        let name = NSTextField()
        let action = AppButton(title: "Reconnect", variant: .muted)
        let remove = AppButton(title: "Remove", variant: .destructive)
        for button in [action, remove] { button.isKeyboardFocusable = true }
        let stops: [NSView] = [name, action, remove]
        #expect(MachineFormOverlay.stop(after: name, by: 1, in: stops) === action)

        action.isEnabled = false

        #expect(MachineFormOverlay.stop(after: name, by: 1, in: stops) === remove)
        #expect(MachineFormOverlay.stop(after: remove, by: -1, in: stops) === name)
    }

    @Test func focusingAnActionThatCannotBePressed_fallsBackToTheName_notOnToRemove() {
        let name = NSTextField()
        let action = AppButton(title: "Reconnect", variant: .muted)
        let remove = AppButton(title: "Remove", variant: .destructive)
        for button in [action, remove] { button.isKeyboardFocusable = true }
        let stops: [NSView] = [name, action, remove]
        #expect(MachineFormOverlay.stop(at: action, in: stops) === action)
        #expect(MachineFormOverlay.stop(at: name, in: stops) === name)

        action.isEnabled = false

        #expect(MachineFormOverlay.stop(at: action, in: stops) === name)
    }

    @Test func reconnect_saysItIsReconnecting_thenHowItEnded_andLeavesSaveLive() throws {
        let fake = Fake()
        let overlay = form(fake)
        let reconnect = action(of: overlay)

        reconnect.onTap()
        #expect(fake.reconnects == 1)
        #expect(fake.changes.isEmpty)
        #expect(line(of: overlay) == "Reconnecting…")
        #expect(!reconnect.isEnabled)
        #expect(try button("Save", in: overlay).isEnabled, "a reconnect holds nothing else")

        fake.reconnected?(Refusal())
        #expect(line(of: overlay) == "Couldn't reconnect to air: the password was wrong")
        #expect(reconnect.isEnabled)

        reconnect.onTap()
        fake.reconnected?(nil)
        #expect(line(of: overlay) == "Reconnected.")
        #expect(overlay.connectionForTesting.lineTone == .muted)
    }

    @Test func update_runsTheCLI_andSaysItUpdated() async throws {
        let fake = Fake()
        let overlay = form(fake, machine: TerminalKit.Machine(id: "c1", name: "air", state: .needsUpdate))
        let update = action(of: overlay)
        #expect(update.title == "Update")

        update.onTap()
        #expect(line(of: overlay) == "Updating air. Its programs keep running.")
        await waitUntil("the update to finish") { update.isEnabled }

        #expect(fake.changes == [.update])
        #expect(line(of: overlay) == "Updated.")
        #expect(fake.outcomes.isEmpty)
    }

    @Test func remove_asksFirst_thenRemovesThroughTheCLI() async throws {
        let fake = Fake()
        let overlay = form(fake)

        try button("Remove", in: overlay).onTap()
        #expect(fake.changes.isEmpty, "nothing goes before the answer")
        let card = try #require(descendants(of: overlay).compactMap { $0 as? ConfirmCard }.first)
        try button("Remove", in: card).onTap()
        await waitUntil("the removal to finish") { !fake.outcomes.isEmpty }

        #expect(fake.changes == [.remove])
        #expect(fake.outcomes == ["removed"])
    }

    @Test func aRenameMadeElsewhere_movesTheUneditedNameField_andTheNextChangeUsesTheNewName() async throws {
        let fake = Fake()
        let overlay = form(fake)
        fake.listed = TerminalKit.Machine(id: "c1", name: "laptop", state: .connected, target: "drew@air.local")

        NotificationCenter.default.post(name: .machinesDidChange, object: nil)
        action(of: overlay).onTap()

        #expect(try nameField(in: overlay).text == "laptop")
        #expect(!overlay.hasUnsavedChanges)
        #expect(fake.names == ["laptop"])
    }

    @Test func cancel_stillLeaves_whileAChangeRuns() async throws {
        let fake = Fake()
        fake.holds = true
        let overlay = form(fake, machine: TerminalKit.Machine(id: "c1", name: "air", state: .needsUpdate))
        action(of: overlay).onTap()
        await waitUntil("the update to start") { fake.hold != nil }

        try button("Cancel", in: overlay).onTap()

        #expect(fake.cancels == 1)
        fake.hold?.resume()
    }
}
