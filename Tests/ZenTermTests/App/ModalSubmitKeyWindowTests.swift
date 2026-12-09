import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ModalSubmitKeyWindowTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        controller = c
        return c
    }

    private func present(_ overlay: ModalOverlay, in c: WindowController) {
        c.presentModalForTesting(overlay)
        c.window.contentView?.layoutSubtreeIfNeeded()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func field(_ overlay: NSView, placeholder: String) throws -> FieldBox {
        try XCTUnwrap(descendants(of: overlay).compactMap { $0 as? FieldBox }.first { $0.placeholder == placeholder })
    }

    private func press(_ code: UInt16, flags: NSEvent.ModifierFlags, in c: WindowController) throws -> Bool {
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.passThroughGuard = { c.passesThrough($0, as: $1, firstResponder: c.window.firstResponder) }
        keys.onReservedChord = { c.handle($0) }
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: c.window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
        guard let routed = keys.route(event) else { return false }
        return c.window.performKeyEquivalent(with: routed)
    }

    private func deliver(_ code: UInt16, flags: NSEvent.ModifierFlags, in c: WindowController) throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: c.window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
        NSApp.postEvent(event, atStart: true)
        _ = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true)
        guard try !press(code, flags: flags, in: c) else { return }
        c.window.firstResponder?.keyDown(with: event)
    }

    private final class Sink {
        var submitCount = 0
    }

    private func makeReportIssue(_ sink: Sink) throws -> ReportIssueOverlay {
        let form = SubmitForms.reportIssue { sink.submitCount += 1 }
        try field(form, placeholder: "A short summary").setText("Split closes the pane")
        try XCTUnwrap(descendants(of: form).compactMap { $0 as? TextAreaBox }.first).setText("It closed the pane")
        return form
    }

    private func makeNewWorktree(_ sink: Sink) throws -> NewWorktreeOverlay {
        let form = SubmitForms.newWorktree { sink.submitCount += 1 }
        let branch = try field(form, placeholder: "feature/name")
        branch.setText("feature/zen-671")
        branch.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: branch.field))
        return form
    }

    private func makeAddSSHHost(_ sink: Sink) throws -> AddSSHHostOverlay {
        let form = SubmitForms.addSSHHost { sink.submitCount += 1 }
        try XCTUnwrap(descendants(of: form).compactMap { $0 as? FieldBox }.first).setText("deploy@10.0.0.5")
        return form
    }

    private func makeWorkspace(_ sink: Sink) throws -> WorkspaceFormOverlay {
        let form = SubmitForms.workspace { sink.submitCount += 1 }
        form.folderFieldForTesting.setText(FileManager.default.temporaryDirectory.path)
        return form
    }

    private func button(_ title: String, in form: NSView) throws -> AppButton {
        try XCTUnwrap(descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == title })
    }

    private func focus(_ view: NSView, in c: WindowController) {
        XCTAssertTrue(c.window.makeFirstResponder(view))
        XCTAssertTrue(KeyboardFocus.isFocused(view, in: c.window), "the \(type(of: view)) has focus")
    }

    func test_commandReturn_submitsReportIssueFromTheTitleField() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeReportIssue(sink)
        present(form, in: c)
        focus(try field(form, placeholder: "A short summary").field, in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_commandReturn_submitsNewWorktreeFromTheBranchField() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeNewWorktree(sink)
        present(form, in: c)
        focus(try field(form, placeholder: "feature/name").field, in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_commandReturn_submitsToolFloatFromTheTitleField() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = SubmitForms.toolFloat { sink.submitCount += 1 }
        present(form, in: c)
        focus(try field(form, placeholder: "Open GitDash").field, in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_commandReturn_submitsAddSSHHostFromTheHostField() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeAddSSHHost(sink)
        present(form, in: c)
        focus(try field(form, placeholder: "user@host or alias").field, in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_commandReturn_submitsAddSSHHostFromTheCancelButton() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeAddSSHHost(sink)
        present(form, in: c)
        focus(try button("Cancel", in: form), in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_return_advancesAddSSHHostFromHostToNameToAdd_withoutSubmitting() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeAddSSHHost(sink)
        present(form, in: c)
        focus(try field(form, placeholder: "user@host or alias").field, in: c)

        try deliver(36, flags: [], in: c)
        XCTAssertTrue(
            KeyboardFocus.isFocused(try field(form, placeholder: "Shown in place of the host").field, in: c.window))
        try deliver(36, flags: [], in: c)
        XCTAssertTrue(KeyboardFocus.isFocused(try button("Add", in: form), in: c.window))

        XCTAssertEqual(sink.submitCount, 0)
    }

    func test_return_advancesReportIssueFromTheTitle_withoutSubmitting() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeReportIssue(sink)
        present(form, in: c)
        focus(try field(form, placeholder: "A short summary").field, in: c)

        try deliver(36, flags: [], in: c)

        let whatHappened = try XCTUnwrap(descendants(of: form).compactMap { $0 as? TextAreaBox }.first)
        XCTAssertTrue(KeyboardFocus.isFocused(whatHappened.textView, in: c.window))
        XCTAssertEqual(sink.submitCount, 0)
    }

    func test_commandReturn_submitsTheWorkspaceFormFromTheNameField() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeWorkspace(sink)
        present(form, in: c)
        focus(form.titleFieldForTesting.field, in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }

    func test_commandReturn_submitsNewWorktreeFromTheBaseSegment() throws {
        let c = makeWindow()
        let sink = Sink()
        let form = try makeNewWorktree(sink)
        present(form, in: c)
        focus(try XCTUnwrap(descendants(of: form).compactMap { $0 as? SegmentedControl }.first), in: c)

        XCTAssertTrue(try press(36, flags: [.command], in: c))

        XCTAssertEqual(sink.submitCount, 1)
    }
}
