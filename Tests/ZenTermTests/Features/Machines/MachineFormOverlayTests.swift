import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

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
            onDone: { outcome in
                switch outcome {
                case .renamed(let name): fake.outcomes.append("renamed \(name)")
                case .removed: fake.outcomes.append("removed")
                }
            },
            onCancel: { fake.cancels += 1 },
            onDismiss: {})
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

    @Test func logIn_runsTheCLIWithAskpass_andARefusalStaysInTheBox() async throws {
        let fake = Fake()
        fake.refusal = Refusal()
        let overlay = form(fake, machine: lockedAir)
        let logIn = action(of: overlay)
        #expect(logIn.title == "Log In")
        #expect(line(of: overlay) == "Log in to reach its workspaces.")

        logIn.onTap()
        #expect(line(of: overlay) == "Logging in to air…")
        #expect(overlay.connectionForTesting.isWorking)
        #expect(!logIn.isEnabled, "one change runs at a time")
        #expect(try !button("Save", in: overlay).isEnabled, "Save waits for the login")
        await waitUntil("the login to fail") { logIn.isEnabled }

        guard case .logIn = try #require(fake.changes.first) else {
            Issue.record("\(fake.changes)")
            return
        }
        #expect(line(of: overlay) == "Couldn't log in to air: the password was wrong")
        #expect(overlay.connectionForTesting.lineTone == .destructive)
        #expect(fake.outcomes.isEmpty)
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
        let overlay = form(fake, machine: lockedAir)
        action(of: overlay).onTap()
        await waitUntil("the login to start") { fake.hold != nil }

        try button("Cancel", in: overlay).onTap()

        #expect(fake.cancels == 1)
        fake.hold?.resume()
    }
}
