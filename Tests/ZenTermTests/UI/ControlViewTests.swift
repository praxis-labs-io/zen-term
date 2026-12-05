import AppKit
import XCTest

@testable import ZenTerm

final class ControlViewTests: WindowTestCase {
    private var window: NSWindow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
    }

    private func mount(_ view: NSView) -> NSView {
        view.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(view)
        view.frame = NSRect(x: 20, y: 20, width: 160, height: ChromeMetrics.Height.control)
        return view
    }

    private func key(_ code: UInt16, _ characters: String, shift: Bool = false) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func test_aFocusedIconButton_activatesOnReturnAndSpace() throws {
        var fired = 0
        let button = IconButton(symbol: "checkmark", accessibilityLabel: "Save") { fired += 1 }
        button.isKeyboardFocusable = true
        _ = mount(button)
        XCTAssertTrue(window.makeFirstResponder(button))

        button.keyDown(with: try key(36, "\r"))
        XCTAssertEqual(fired, 1, "Return did not activate")
        button.keyDown(with: try key(49, " "))
        XCTAssertEqual(fired, 2, "Space did not activate")
    }

    func test_tabAndShiftTab_handFocusOnThroughTheButtonsCallbacks() throws {
        let save = IconButton(symbol: "checkmark", accessibilityLabel: "Save") {}
        let cancel = IconButton(symbol: "xmark", accessibilityLabel: "Cancel") {}
        for (index, button) in [save, cancel].enumerated() {
            button.isKeyboardFocusable = true
            _ = mount(button)
            button.frame.origin.x = 20 + CGFloat(index) * 60
        }
        save.onTab = { [unowned self] in window.makeFirstResponder(cancel) }
        cancel.onBacktab = { [unowned self] in window.makeFirstResponder(save) }
        XCTAssertTrue(window.makeFirstResponder(save))

        save.keyDown(with: try key(48, "\t"))
        XCTAssertTrue(window.firstResponder === cancel, "Tab did not reach the next button")

        cancel.keyDown(with: try key(48, "\u{19}", shift: true))
        XCTAssertTrue(window.firstResponder === save, "Shift-Tab did not come back")
    }
}
