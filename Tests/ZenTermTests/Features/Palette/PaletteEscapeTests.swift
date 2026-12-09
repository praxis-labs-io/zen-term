import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class PaletteEscapeTests: WindowTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    func test_commandPalette_escDismisses() throws {
        var dismissed = false
        let overlay = CommandPaletteOverlay(commands: { [] }, onRun: { _ in }, onDismiss: { dismissed = true })
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        self.window = window
        let field = try XCTUnwrap(
            descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
        window.makeFirstResponder(field)
        let esc = try TypedKey.escape.event(in: window)

        XCTAssertTrue(try XCTUnwrap(window.contentView).performKeyEquivalent(with: esc), "the card root must claim Esc")

        XCTAssertTrue(dismissed)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
