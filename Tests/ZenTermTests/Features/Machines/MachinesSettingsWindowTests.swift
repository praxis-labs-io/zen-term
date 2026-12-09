import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class MachinesSettingsWindowTests: WindowTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func withMachinesForm(
        reconnect: @escaping (String) -> Void = { _ in },
        _ body: (_ content: NSView, _ form: MachineFormOverlay) throws -> Void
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
                TerminalKit.Machine(id: "c2", name: "box", state: .needsLogin, target: "box"),
            ]
        }
        c.machineActions = {
            MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: reconnect, bundledBuild: { nil }, setup: MachineSetup.neverRuns)
        }
        c.mountAndStart()
        let content = try XCTUnwrap(c.window.contentView)

        c.openSettings(landing: .machines)
        waitUntil(descendants(of: content).contains { $0 is MachineRow }, "Settings to land on Machines")
        content.layoutSubtreeIfNeeded()
        let box = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineRow }.last)
        try sendClick(to: box)

        let form = try XCTUnwrap(descendants(of: content).compactMap { $0 as? MachineFormOverlay }.first)
        try body(content, form)
    }

    func test_aClickOnAMachineRow_opensThatMachinesForm() throws {
        try withMachinesForm { _, form in
            let fields = descendants(of: form).compactMap { $0 as? FieldBox }
            XCTAssertEqual(fields.last?.text, "box")
            XCTAssertTrue(fields.first?.field.stringValue.hasPrefix("box") == true)
        }
    }

    func test_aClickOnReconnect_dialsThatMachine() throws {
        var dialed: [String] = []
        try withMachinesForm(
            reconnect: { dialed.append($0) },
            { content, form in
                content.layoutSubtreeIfNeeded()
                let reconnect = try XCTUnwrap(
                    descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == "Reconnect" })
                let center = reconnect.convert(NSPoint(x: reconnect.bounds.midX, y: reconnect.bounds.midY), to: nil)
                let hit = content.hitTest(content.convert(center, from: nil))
                XCTAssertTrue(hit === reconnect, "the click lands on Reconnect, not \(String(describing: hit))")
                (hit as? NSButton)?.performClick(nil)
                XCTAssertEqual(dialed, ["box"])
            })
    }
}
