import AppKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaletteKeyWiringTests: WindowTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    func test_commandPalette_escDismisses() throws {
        var dismissed = false
        let overlay = CommandPaletteOverlay(commands: { [] }, onRun: { _ in }, onDismiss: { dismissed = true })
        let window = try mount(overlay)
        let esc = try TypedKey.escape.event(in: window)

        XCTAssertTrue(try XCTUnwrap(window.contentView).performKeyEquivalent(with: esc), "the card root must claim Esc")

        XCTAssertTrue(dismissed)
    }

    func test_repoPicker_shiftReturnInTheSearchField_opensTheWorkspace() throws {
        var chosen: [String] = []
        let overlay = RepoPickerOverlay(
            entries: [
                Workspace(title: "alpha", path: URL(fileURLWithPath: "/zenterm-key-wiring/alpha"), tabs: [], env: [:])
            ],
            onChoose: { workspace, _ in chosen.append(workspace.title) }, onAddWorkspace: {},
            onNewWorkspace: { _ in }, onDismiss: {})
        let window = try mount(overlay)
        let shiftReturn = try TypedKey.chord("\r", .shift, keyCode: 36).event(in: window)
        NSApp.postEvent(shiftReturn, atStart: true)
        let dequeued = try XCTUnwrap(
            NSApp.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true))

        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the search field's editor has focus")
        editor.keyDown(with: dequeued)

        XCTAssertEqual(chosen, ["alpha"])
    }

    private func mount(_ overlay: PaletteOverlay) throws -> NSWindow {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        self.window = window
        let field = try XCTUnwrap(
            descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
        XCTAssertTrue(window.makeFirstResponder(field))
        return window
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
