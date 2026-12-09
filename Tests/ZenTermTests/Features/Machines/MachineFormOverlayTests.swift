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
                reconnect: { name in
                    fake.reconnects += 1
                    fake.names.append(name)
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

    private func message(in view: NSView) -> String? {
        descendants(of: view).compactMap { $0 as? FormErrorLabel }.first { !$0.isHidden }?.stringValue
    }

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

    @Test func theUpdateButton_showsOnceThisMacsBuildIsKnownToDiffer() async throws {
        let fake = Fake()
        fake.bundledBuild = "def"
        let overlay = form(fake)
        let update = try button("Update", in: overlay)

        await waitUntil("Update to show") { !update.isHidden }

        fake.listed = TerminalKit.Machine(
            id: "c1", name: "air", state: .connected, target: "drew@air.local", build: "def")
        NotificationCenter.default.post(name: .machinesDidChange, object: nil)

        #expect(update.isHidden, "the machine now runs this Mac's build")
    }

    @Test func thePalettesLogInAndUpdate_runInTheForm_showingTheirProgress() async throws {
        let fake = Fake()
        fake.holds = true
        let overlay = form(fake)

        overlay.start(.logIn(machine: "air"))
        await waitUntil("login to run") { fake.hold != nil }
        guard case .logIn = fake.changes.last else {
            Issue.record("\(fake.changes)")
            return
        }
        #expect(message(in: overlay) == "Logging in to air…")
        fake.hold?.resume()
        fake.hold = nil
        await waitUntil("login to end") { message(in: overlay) == nil }

        overlay.start(.update(machine: "air"))
        await waitUntil("update to run") { fake.hold != nil }
        #expect(fake.changes.last == .update)
        fake.hold?.resume()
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

    @Test func logIn_runsTheCLIWithAskpass_andARefusalStaysInTheForm() async throws {
        let fake = Fake()
        fake.refusal = Refusal()
        let overlay = form(fake)
        let logIn = try button("Log In", in: overlay)

        logIn.onTap()
        #expect(message(in: overlay) == "Logging in to air…")
        #expect(!logIn.isEnabled, "one change runs at a time")
        await waitUntil("the login to fail") { logIn.isEnabled }

        guard case .logIn = try #require(fake.changes.first) else {
            Issue.record("\(fake.changes)")
            return
        }
        #expect(message(in: overlay) == "Couldn't log in to air: the password was wrong")
        #expect(fake.outcomes.isEmpty)
    }

    @Test func reconnect_asksForADialNow() throws {
        let fake = Fake()
        let overlay = form(fake)

        try button("Reconnect", in: overlay).onTap()

        #expect(fake.reconnects == 1)
        #expect(fake.changes.isEmpty)
    }

    @Test func update_runsTheCLI_andStaysInTheForm() async throws {
        let fake = Fake()
        let overlay = form(fake, machine: TerminalKit.Machine(id: "c1", name: "air", state: .needsUpdate))
        let update = try button("Update", in: overlay)
        #expect(!update.isHidden)

        update.onTap()
        #expect(message(in: overlay) == "Updating air. Its programs keep running.")
        await waitUntil("the update to finish") { update.isEnabled }

        #expect(fake.changes == [.update])
        #expect(message(in: overlay) == nil)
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
        try button("Reconnect", in: overlay).onTap()

        #expect(try nameField(in: overlay).text == "laptop")
        #expect(!overlay.hasUnsavedChanges)
        #expect(fake.names == ["laptop"])
    }

    @Test func cancel_stillLeaves_whileAChangeRuns() async throws {
        let fake = Fake()
        fake.holds = true
        let overlay = form(fake)
        try button("Log In", in: overlay).onTap()
        await waitUntil("the login to start") { fake.hold != nil }

        try button("Cancel", in: overlay).onTap()

        #expect(fake.cancels == 1)
        fake.hold?.resume()
    }
}
