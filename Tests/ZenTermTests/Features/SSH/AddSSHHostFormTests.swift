import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// The add and edit host form's validation, submit and remove, with the form in no window.
@Suite(.leakChecked)
@MainActor
struct AddSSHHostFormTests {
    private final class Outcomes {
        var submitted: [SSHHostEntry] = []
        var cancelled = 0
        var dismissed = 0
        var removed = 0
        var removalSession: SSHConnection.State?
    }

    private let outcomes = Outcomes()

    private let devbox = AddSSHHostOverlay.Mode.edit(SSHHostEntry(alias: "devbox", name: "Build box"), address: nil)

    private func form(
        _ mode: AddSSHHostOverlay.Mode = .add(taken: []), removable: Bool = false
    ) -> AddSSHHostOverlay {
        let outcomes = outcomes
        let overlay = AddSSHHostOverlay(
            mode: mode,
            removal: removable
                ? AddSSHHostOverlay.Removal(
                    session: { outcomes.removalSession },
                    perform: {
                        outcomes.removed += 1
                        return nil
                    }) : nil,
            onSubmit: {
                outcomes.submitted.append($0)
                return nil
            },
            onCancel: { outcomes.cancelled += 1 },
            onDismiss: { outcomes.dismissed += 1 })
        overlay.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        return overlay
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func fields(in overlay: NSView) -> [FieldBox] {
        descendants(of: overlay).compactMap { $0 as? FieldBox }
    }

    private func hostField(in overlay: NSView) throws -> FieldBox {
        try #require(fields(in: overlay).first)
    }

    private func nameField(in overlay: NSView) throws -> FieldBox {
        let fields = fields(in: overlay)
        try #require(fields.count == 2)
        return fields[1]
    }

    private func button(_ title: String, in view: NSView) -> AppButton? {
        descendants(of: view).compactMap { $0 as? AppButton }.first { $0.title == title }
    }

    private func confirmCard(in overlay: NSView) -> ConfirmCard? {
        descendants(of: overlay).compactMap { $0 as? ConfirmCard }.first
    }

    private func visibleMessage(in overlay: NSView) -> String? {
        descendants(of: overlay).compactMap { $0 as? NSTextField }
            .first { !$0.isHidden && $0.textColor == Theme.current.chrome.destructive.nsColor }?.stringValue
    }

    private func submitByChord(_ overlay: AddSSHHostOverlay) throws {
        _ = overlay.performKeyEquivalent(with: try TypedKey.chord("\r", .command, keyCode: 36).event())
    }

    @Test func aTypedNameIsSubmittedTrimmed() throws {
        let overlay = form()
        try hostField(in: overlay).setText("deploy@10.0.0.5")
        try nameField(in: overlay).setText("  Deploy box ")

        try submitByChord(overlay)

        #expect(outcomes.submitted == [SSHHostEntry(alias: "deploy@10.0.0.5", name: "Deploy box")])
    }

    @Test func aNameWithAQuoteIsRefused() throws {
        let overlay = form()
        try hostField(in: overlay).setText("deploy@10.0.0.5")
        try nameField(in: overlay).setText("The \"box\"")

        try submitByChord(overlay)

        #expect(visibleMessage(in: overlay) == "Can't contain \".")
        #expect(outcomes.submitted == [])
    }

    @Test(arguments: [
        ("   ", "Enter a host."),
        ("dev box", "Can't contain spaces, commas, # or \"."),
        ("dev,box", "Can't contain spaces, commas, # or \"."),
        ("-oProxyCommand=x", "Can't start with -."),
        ("devbox:", "Can't end with :."),
    ])
    func aHostItCannotSaveStaysOpenWithAMessage(host: String, message: String) throws {
        let overlay = form()
        try hostField(in: overlay).setText(host)

        try submitByChord(overlay)

        #expect(visibleMessage(in: overlay) == message)
        #expect(outcomes.submitted == [])
    }

    @Test func aHostEndingWithAColonWouldReadBackWithoutIt() {
        #expect(SSHHostEntry(configValue: "devbox:")?.alias == "devbox")
    }

    @Test func editingRefusesANameWithAQuote() throws {
        let overlay = form(.edit(SSHHostEntry(alias: "devbox"), address: nil))
        try nameField(in: overlay).setText("The \"box\"")

        try submitByChord(overlay)

        #expect(visibleMessage(in: overlay) == "Can't contain \".")
        #expect(outcomes.submitted == [])
    }

    @Test func editingOffersRemoveAndAddingDoesNot() {
        #expect(button("Remove", in: form(devbox, removable: true)) != nil)
        #expect(button("Remove", in: form()) == nil)
        #expect(button("Remove", in: form(devbox)) == nil)
    }

    @Test func commandReturnWhileDismissingDoesNotSubmit() throws {
        let overlay = form()
        try hostField(in: overlay).setText("deploy@10.0.0.5")
        overlay.animateOut {}

        try submitByChord(overlay)

        #expect(outcomes.submitted == [])
    }

    @Test func removeWhileDismissingDoesNotRemove() throws {
        let overlay = form(devbox, removable: true)
        let remove = try #require(button("Remove", in: overlay))
        overlay.animateOut {}

        remove.onTap()

        #expect(outcomes.removed == 0)
    }

    @Test func removingAnOpenHostAsksFirstAndOnlyConfirmingRemoves() throws {
        outcomes.removalSession = .connected
        let overlay = form(devbox, removable: true)
        try #require(button("Remove", in: overlay)).onTap()

        let card = try #require(confirmCard(in: overlay))
        let texts = descendants(of: card).compactMap { ($0 as? NSTextField)?.stringValue }
        #expect(texts.contains("Remove Build box"))
        #expect(texts.contains("Removing Build box will disconnect it and stop everything running in it."))
        #expect(outcomes.removed == 0)

        try #require(button("Remove", in: card)).onTap()

        #expect(outcomes.removed == 1)
    }

    @Test func commandReturnWithTheRemoveWarningUpDoesNotSave() throws {
        outcomes.removalSession = .connected
        let overlay = form(devbox, removable: true)
        try #require(button("Remove", in: overlay)).onTap()
        #expect(confirmCard(in: overlay) != nil)

        try submitByChord(overlay)

        #expect(outcomes.submitted == [])
        #expect(outcomes.removed == 0)
    }

    @Test func escapeCancels() throws {
        let overlay = form()

        _ = overlay.performKeyEquivalent(with: try TypedKey.escape.event())

        #expect(outcomes.cancelled == 1)
    }

    @Test func aBackdropClickDismissesRatherThanCancels() throws {
        let overlay = form()
        let backdrop = try #require(overlay.subviews.compactMap { $0 as? BackdropView }.first)

        backdrop.mouseDown(with: NSEvent())

        #expect(outcomes.dismissed == 1)
        #expect(outcomes.cancelled == 0)
    }

    @Test func removingAHostWhileItConnectsSaysItStopsConnecting() {
        let prompt = AddSSHHostOverlay.removePrompt(named: "devbox", session: .connecting)

        guard case .message(let text) = prompt.body else {
            Issue.record("a remove prompt is a message")
            return
        }
        #expect(text == "Removing devbox will stop connecting to it and close its tabs.")
    }
}
