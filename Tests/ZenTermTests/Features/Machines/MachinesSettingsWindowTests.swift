import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class MachinesSettingsWindowTests: WindowTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func withMachinesSettings(
        reconnect: @escaping (String) -> Void = { _ in },
        _ body: (_ content: NSView) throws -> Void
    ) throws {
        let originalSurface = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        // swiftlint:disable:next window_controller_in_tests - the wiring tests for Settings > Machines
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        defer {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            TerminalSurfaceFactory.makeOverride = originalSurface
        }
        c.listMachines = {
            [
                TerminalKit.Machine(id: "c1", name: "air", state: .connected, target: "drew@air.local"),
                TerminalKit.Machine(id: "c2", name: "box", state: .unreachable, target: "me@box"),
            ]
        }
        c.machineActions = {
            MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { name, _ in reconnect(name) }, bundledBuild: { nil },
                setup: MachineSetup.neverRuns)
        }
        c.mountAndStart()
        let content = try XCTUnwrap(c.window.contentView)

        c.openSettings(landing: .machines)
        waitUntil(descendants(of: content).contains { $0 is MachineRow }, "Settings to land on Machines")
        content.layoutSubtreeIfNeeded()
        try body(content)
    }

    private func withMachinesForm(
        reconnect: @escaping (String) -> Void = { _ in },
        _ body: (_ content: NSView, _ form: MachineFormOverlay) throws -> Void
    ) throws {
        try withMachinesSettings(reconnect: reconnect) { content in
            let box = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineRow }.last)
            try sendClick(to: box)

            let form = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineFormOverlay }.first)
            try body(content, form)
        }
    }

    private func click(_ button: AppButton, in content: NSView) {
        let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let hit = content.hitTest(content.convert(center, from: nil))
        XCTAssertTrue(hit === button, "the click lands on \(button.title), not \(String(describing: hit))")
        (hit as? NSButton)?.performClick(nil)
    }

    func test_aClickOnAddMachine_opensTheAddMachineCard() throws {
        try withMachinesSettings { content in
            let add = try XCTUnwrap(
                descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == "＋ Add Machine" })

            click(add, in: content)

            XCTAssertTrue(descendants(of: content).contains { $0 is MachineSetupOverlay })
        }
    }

    func test_aClickOnAMachineRow_opensThatMachinesForm_whereAClickOnReconnectDialsIt() throws {
        var dialed: [String] = []
        try withMachinesForm(
            reconnect: { dialed.append($0) },
            { content, form in
                XCTAssertEqual(descendants(of: form).compactMap { $0 as? FieldBox }.last?.text, "box")
                XCTAssertEqual(form.connectionForTesting.address, "me@box")
                content.layoutSubtreeIfNeeded()
                let reconnect = try XCTUnwrap(
                    descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == "Reconnect" })
                click(reconnect, in: content)
                XCTAssertEqual(dialed, ["box"])
            })
    }
}
