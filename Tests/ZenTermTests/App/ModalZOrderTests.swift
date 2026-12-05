import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class ModalZOrderTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        Motion.isReduceMotionEnabled = { true }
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
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        c.window.makeKeyAndOrderFront(nil)
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func openCard(in c: WindowController) throws -> NSView {
        c.handle(.openSettings)
        let content = try XCTUnwrap(c.window.contentView)
        return try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? ModalOverlay }.first, "no card is mounted")
    }

    func test_newToolCommand_opensTheFormInCreateState_andClosesToNothing() throws {
        let c = makeWindow()
        let content = try XCTUnwrap(c.window.contentView)

        c.handle(.newTool)

        let form = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? ToolFloatFormOverlay }.first,
            "the New Tool command has to open the tool-float form")
        let headers = descendants(of: form).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(headers.contains("New Tool Float"), "in create state, not editing: \(headers)")

        let cancel = try XCTUnwrap(
            descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == "Cancel" })
        cancel.onTap()

        XCTAssertTrue(
            descendants(of: content).compactMap { $0 as? SettingsOverlay }.isEmpty,
            "cancelling hands back to where it came from, which from ⌘P is nothing")
        XCTAssertTrue(
            descendants(of: content).compactMap { $0 as? ToolFloatFormOverlay }.isEmpty,
            "and the form itself is gone")
    }

    func test_reportIssue_isRefusedWhileAConfirmIsWaiting() throws {
        let c = makeWindow()
        var confirmed = 0
        c.presentConfirm(
            ConfirmPrompt(title: "Close 2 panes", body: .message("This closes both."), confirmLabel: "Close"),
            onConfirm: { confirmed += 1 })

        c.openReportIssue()

        let content = try XCTUnwrap(c.window.contentView)
        XCTAssertTrue(
            descendants(of: content).compactMap { $0 as? ReportIssueOverlay }.isEmpty,
            "the confirm has to be answered before a card can cover it")
        XCTAssertTrue(c.isConfirmOpen, "and it is still up, waiting")
        XCTAssertEqual(confirmed, 0)
    }

    func test_newToolFromInsideSettings_handsBackToSettings() throws {
        let c = makeWindow()
        _ = try openCard(in: c)

        c.handle(.newTool)
        let content = try XCTUnwrap(c.window.contentView)
        let form = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? ToolFloatFormOverlay }.first)
        let cancel = try XCTUnwrap(
            descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == "Cancel" })
        cancel.onTap()

        XCTAssertFalse(
            descendants(of: content).compactMap { $0 as? SettingsOverlay }.isEmpty,
            "cancelling returns to the card the chord closed")
    }
}
