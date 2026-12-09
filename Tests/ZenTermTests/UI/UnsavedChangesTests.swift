import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .reducedMotion)
@MainActor
struct UnsavedChangesTests {
    private final class Sink {
        var cancelled = 0
        var dismissed = 0
        var backdropCancels = false
    }

    enum Exit: CaseIterable {
        case escape, backdrop
    }

    private typealias Change = (ModalShell) throws -> Void

    @Test(arguments: Exit.allCases)
    func workspaceForm_asksBeforeDroppingChanges(exit: Exit) throws {
        try expectAsksBeforeDroppingChanges(by: exit, makeWorkspaceForm) { try typeIntoFirstField("api", of: $0) }
    }

    @Test(arguments: Exit.allCases)
    func sshHostForm_asksBeforeDroppingChanges(exit: Exit) throws {
        try expectAsksBeforeDroppingChanges(by: exit, makeSSHHostForm) { try typeIntoFirstField("deploy@box", of: $0) }
    }

    @Test(arguments: Exit.allCases)
    func reportIssueForm_asksBeforeDroppingChanges(exit: Exit) throws {
        try expectAsksBeforeDroppingChanges(by: exit, makeReportIssueForm) { form in
            try #require(descendants(of: form).compactMap { $0 as? TextAreaBox }.first).setText("It hung.")
        }
    }

    @Test(arguments: Exit.allCases)
    func newWorktreeForm_asksBeforeDroppingChanges(exit: Exit) throws {
        try expectAsksBeforeDroppingChanges(by: exit, makeNewWorktreeForm) {
            try typeIntoFirstField("feature/x", of: $0)
        }
    }

    @Test func typingAndErasingBackToTheOpeningText_closesWithoutAsking() throws {
        let (form, sink) = makeSSHHostForm()
        try typeIntoFirstField("x", of: form)
        try typeIntoFirstField("", of: form)

        _ = form.performKeyEquivalent(with: try TypedKey.escape.event())

        #expect(!form.isShowingOverlaidCard)
        #expect(sink.cancelled == 1)
    }

    @Test func workspaceForm_addingATabIsAChange_butSelectingOneIsNot() throws {
        let editing = Workspace(
            title: "api", path: FileManager.default.temporaryDirectory,
            tabs: [Workspace.Tab(name: "one"), Workspace.Tab(name: "two")], env: [:])
        let (selecting, selectingSink) = makeWorkspaceForm(editing: editing)
        _ = try #require(selecting as? WorkspaceFormOverlay).handle(.nextTab)
        _ = selecting.performKeyEquivalent(with: try TypedKey.escape.event())
        #expect(!selecting.isShowingOverlaidCard)
        #expect(selectingSink.cancelled == 1)

        let (adding, addingSink) = makeWorkspaceForm(editing: editing)
        _ = try #require(adding as? WorkspaceFormOverlay).handle(.newTab)
        _ = adding.performKeyEquivalent(with: try TypedKey.escape.event())
        #expect(adding.isShowingOverlaidCard)
        #expect(addingSink.cancelled == 0)
    }

    @Test func workspaceForm_backdropDuringATabRename_asksAboutTheTypedName() throws {
        let editing = Workspace(
            title: "api", path: FileManager.default.temporaryDirectory, tabs: [Workspace.Tab(name: "one")], env: [:])
        let (shell, sink) = makeWorkspaceForm(editing: editing)
        let form = try #require(shell as? WorkspaceFormOverlay)
        _ = form.handle(.renameTab)
        let chip = try #require(form.tabStripForTesting.selectedChip)
        #expect(chip.isRenaming, "premise: the rename is open")
        chip.renameFieldForTesting.stringValue = "logs"

        try clickBackdrop(of: form)

        #expect(form.isShowingOverlaidCard)
        #expect(sink.dismissed == 0)
    }

    @Test func toolFloatForm_changingASegmentIsAChange() throws {
        let (form, sink) = makeToolFloatForm()
        try #require(descendants(of: form).compactMap { $0 as? SegmentedControl }.first).setSelection(1)

        try clickBackdrop(of: form)

        #expect(form.isShowingOverlaidCard)
        #expect(sink.dismissed == 0)
    }

    private func expectAsksBeforeDroppingChanges(
        by exit: Exit, _ make: () -> (ModalShell, Sink), change: Change,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let (clean, cleanSink) = make()
        try leave(clean, by: exit)
        #expect(!clean.isShowingOverlaidCard, "unchanged", sourceLocation: sourceLocation)
        #expect(exitCount(cleanSink, exit) == 1, "unchanged closes", sourceLocation: sourceLocation)

        let (form, sink) = make()
        try change(form)
        try leave(form, by: exit)
        let card = try #require(form.confirm.card, "changed asks", sourceLocation: sourceLocation)
        #expect(sink.cancelled + sink.dismissed == 0, "the form stays open", sourceLocation: sourceLocation)

        try #require(button("Discard Changes", in: card), sourceLocation: sourceLocation).onTap()
        #expect(exitCount(sink, exit) == 1, "Discard completes the exit", sourceLocation: sourceLocation)

        let (cancelling, cancelSink) = make()
        try change(cancelling)
        try #require(button("Cancel", in: cancelling), sourceLocation: sourceLocation).onTap()
        #expect(!cancelling.isShowingOverlaidCard, "Cancel never asks", sourceLocation: sourceLocation)
        #expect(cancelSink.cancelled == 1, sourceLocation: sourceLocation)
    }

    private func exitCount(_ sink: Sink, _ exit: Exit) -> Int {
        exit == .escape || sink.backdropCancels ? sink.cancelled : sink.dismissed
    }

    private func leave(_ form: ModalShell, by exit: Exit) throws {
        switch exit {
        case .escape: _ = form.performKeyEquivalent(with: try TypedKey.escape.event())
        case .backdrop: try clickBackdrop(of: form)
        }
    }

    private func makeToolFloatForm() -> (ModalShell, Sink) {
        let sink = Sink()
        let form = ToolFloatFormOverlay(
            editing: nil, existingIDs: [], capturer: nil, onSubmit: { _ in nil },
            onCancel: { sink.cancelled += 1 }, onDismiss: { sink.dismissed += 1 })
        return (form, sink)
    }

    private func makeWorkspaceForm() -> (ModalShell, Sink) { makeWorkspaceForm(editing: nil) }

    private func makeWorkspaceForm(editing: Workspace?) -> (ModalShell, Sink) {
        let sink = Sink()
        let form = WorkspaceFormOverlay(
            editing: editing, existingTitles: [], onSubmit: { _ in nil },
            onCancel: { sink.cancelled += 1 }, onDismiss: { sink.dismissed += 1 })
        return (form, sink)
    }

    private func makeSSHHostForm() -> (ModalShell, Sink) {
        let sink = Sink()
        let form = AddSSHHostOverlay(
            mode: .add(taken: []), onSubmit: { _ in nil },
            onCancel: { sink.cancelled += 1 }, onDismiss: { sink.dismissed += 1 })
        return (form, sink)
    }

    private func makeReportIssueForm() -> (ModalShell, Sink) {
        let sink = Sink()
        sink.backdropCancels = true
        let form = ReportIssueOverlay(
            report: SystemReport(appVersion: "0.3.0", build: "1", osVersion: "15.5", architecture: "arm64"),
            onOpenURL: { _ in nil }, onExportDiagnostics: {}, onCancel: { sink.cancelled += 1 })
        return (form, sink)
    }

    private func makeNewWorktreeForm() -> (ModalShell, Sink) {
        let sink = Sink()
        let form = NewWorktreeOverlay(
            workspace: Workspace(
                title: "ZenTerm", path: URL(fileURLWithPath: "/tmp/zenterm-fixture"), tabs: [], env: [:]),
            options: WorktreeStore.CreateOptions(
                branches: [], defaultBase: "origin/main", currentBranch: "main", holders: [:]),
            onSubmit: { _ in }, onCancel: { sink.cancelled += 1 }, onDismiss: { sink.dismissed += 1 })
        return (form, sink)
    }

    private func typeIntoFirstField(_ text: String, of form: ModalShell) throws {
        try #require(descendants(of: form).compactMap { $0 as? FieldBox }.first).setText(text)
    }

    private func button(_ title: String, in view: NSView) -> AppButton? {
        descendants(of: view).compactMap { $0 as? AppButton }.first { $0.title == title }
    }

    private func clickBackdrop(of form: ModalShell) throws {
        try #require(form.subviews.compactMap { $0 as? BackdropView }.first).mouseDown(with: NSEvent())
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
