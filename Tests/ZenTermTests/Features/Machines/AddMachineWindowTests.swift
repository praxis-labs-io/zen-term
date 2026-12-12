import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class AddMachineWindowTests: WindowTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func withWindow(
        machines: [TerminalKit.Machine] = [],
        reconnect: @escaping (String) -> Void = { _ in },
        _ body: (_ c: WindowController, _ content: NSView, _ cli: FakeMachineCLI) throws -> Void
    ) throws {
        let originalSurface = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        let configRoot = try makeTempDir()
        ConfigLoader.defaultRootOverrideForTesting = configRoot
        // swiftlint:disable:next window_controller_in_tests - the wiring tests for the machine setup card
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        defer {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            TerminalSurfaceFactory.makeOverride = originalSurface
            ConfigLoader.defaultRootOverrideForTesting = nil
        }
        let cli = FakeMachineCLI()
        let logins = MachineLogins(after: { _, _ in })
        c.listMachines = { machines }
        c.machineActions = {
            MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { name, _ in reconnect(name) }, bundledBuild: { nil },
                setup: { MachineSetup(job: $0, runner: cli.runner, logins: logins, loginAskpass: { _ in nil }) })
        }
        c.mountAndStart()
        try body(c, try XCTUnwrap(c.window.contentView), cli)
    }

    private func withAddMachineCard(
        _ body: (_ content: NSView, _ card: MachineSetupOverlay, _ cli: FakeMachineCLI) throws -> Void
    ) throws {
        try withWindow { c, content, cli in
            c.handle(.toggleCommandPalette)
            try sendKeys(typing: "Add Machine", to: c)
            try sendKeys([.returnKey], to: c)

            let card = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineSetupOverlay }.first)
            try body(content, card, cli)
            card.cancelButtonForTesting.onTap()
        }
    }

    private func clickStateIcon(of machine: String, in c: WindowController, content: NSView) throws {
        c.machinesChanged()
        content.layoutSubtreeIfNeeded()
        let header = try XCTUnwrap(c.sidebarForTesting.view.sectionsForTesting.first { $0.machine == machine })
        let icon = try XCTUnwrap(header.stateButtonForTesting)
        let center = icon.convert(NSPoint(x: icon.bounds.midX, y: icon.bounds.midY), to: nil)
        let hit = try XCTUnwrap(content.hitTest(content.convert(center, from: nil)))
        XCTAssertTrue(hit.isDescendant(of: icon), "the click lands on the state icon, not \(hit)")
        try sendClick(to: hit)
    }

    func test_aClickOnAMachinesLockIcon_runsThePalettesLogInInTheSetupCard() throws {
        let air = TerminalKit.Machine(id: "id-air", name: "air", state: .needsLogin, target: "drew@air.local")
        try withWindow(machines: [air]) { c, content, cli in
            try clickStateIcon(of: "id-air", in: c, content: content)

            let card = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineSetupOverlay }.first)
            waitUntil(cli.isWaiting, "the login to run")
            XCTAssertEqual(cli.calls.first, .change(.logIn(askpass: nil), machine: "air"))
            card.cancelButtonForTesting.onTap()
            cli.finish(.failure(CancellationError()))
        }
    }

    func test_aClickOnAnUnreachableMachinesRefreshIcon_reconnectsIt_withNoCard() throws {
        let air = TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable, target: "drew@air.local")
        var reconnected: [String] = []
        let body: (WindowController, NSView, FakeMachineCLI) throws -> Void = { c, content, cli in
            try self.clickStateIcon(of: "id-air", in: c, content: content)

            XCTAssertEqual(reconnected, ["air"])
            XCTAssertTrue(self.descendants(of: content).allSatisfy { !($0 is MachineSetupOverlay) })
            XCTAssertTrue(cli.calls.isEmpty)
        }
        try withWindow(machines: [air], reconnect: { reconnected.append($0) }, body)
    }

    func test_thePalettesAddMachine_opensTheCardOnTheTarget_andAClickOnAddRunsIt() throws {
        try withAddMachineCard { content, card, cli in
            let editor = try XCTUnwrap(content.window?.firstResponder as? NSText)
            XCTAssertTrue(editor.delegate === card.targetFieldForTesting.field, "the card opens on the target")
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

    func test_aClickOnTheRetiredRemoteHostsToastsAddMachine_opensTheSetupCard_andTakesTheToastDown() throws {
        try withWindow { c, content, _ in
            c.offerAddMachine(RetiredSettingNotice.Setting.remoteHosts.toast)
            content.layoutSubtreeIfNeeded()
            let toast = try XCTUnwrap(descendants(of: content).compactMap { $0 as? ToastView }.first)
            let add = try XCTUnwrap(
                descendants(of: toast).compactMap { $0 as? AppButton }.first { $0.title == "Add Machine" })
            let center = add.convert(NSPoint(x: add.bounds.midX, y: add.bounds.midY), to: nil)
            let hit = content.hitTest(content.convert(center, from: nil))
            XCTAssertTrue(hit === add, "the click lands on Add Machine, not \(String(describing: hit))")

            (hit as? NSButton)?.performClick(nil)

            let card = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineSetupOverlay }.first)
            waitUntil(descendants(of: content).allSatisfy { !($0 is ToastView) }, "the toast to come down")
            card.cancelButtonForTesting.onTap()
        }
    }
}
