import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class AddMachineWindowTests: WindowTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func withAddMachineCard(
        _ body: (_ content: NSView, _ card: MachineSetupOverlay, _ cli: FakeMachineCLI) throws -> Void
    )
        throws
    {
        let originalSurface = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        // swiftlint:disable:next window_controller_in_tests - the wiring tests for the Add Machine card
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        defer {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            TerminalSurfaceFactory.makeOverride = originalSurface
        }
        let cli = FakeMachineCLI()
        let logins = MachineLogins(after: { _, _ in })
        c.listMachines = { [] }
        c.machineActions = {
            MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { _, _ in }, bundledBuild: { nil },
                setup: { MachineSetup(job: $0, runner: cli.runner, logins: logins, loginAskpass: { _ in nil }) })
        }
        c.mountAndStart()
        let content = try XCTUnwrap(c.window.contentView)

        c.handle(.toggleCommandPalette)
        try sendKeys(typing: "Add Machine", to: c)
        try sendKeys([.returnKey], to: c)

        let card = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineSetupOverlay }.first)
        try body(content, card, cli)
        card.cancelButtonForTesting.onTap()
    }

    func test_thePalettesAddMachine_opensTheCard_onTheTargetField() throws {
        try withAddMachineCard { content, card, _ in
            let editor = try XCTUnwrap(content.window?.firstResponder as? NSText)
            XCTAssertTrue(editor.delegate === card.targetFieldForTesting.field)
        }
    }

    func test_aClickOnAdd_runsTheAdd() throws {
        try withAddMachineCard { content, card, cli in
            let target = card.targetFieldForTesting.box
            target.setText("me@box")
            target.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: target.field))
            content.layoutSubtreeIfNeeded()
            let add = card.primaryButtonForTesting
            let center = add.convert(NSPoint(x: add.bounds.midX, y: add.bounds.midY), to: nil)
            let hit = content.hitTest(content.convert(center, from: nil))
            XCTAssertTrue(hit === add, "the click lands on Add, not \(String(describing: hit))")

            (hit as? NSButton)?.performClick(nil)

            waitUntil(cli.isWaiting, "the add to run")
            XCTAssertEqual(cli.calls.first, .add(MachineAdd(target: "me@box"), token: nil))
            cli.finish(.failure(CancellationError()))
        }
    }
}
