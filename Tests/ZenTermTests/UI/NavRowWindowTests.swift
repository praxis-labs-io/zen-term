import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class NavRowWindowTests: WindowTestCase {
    func test_click_takesFocus() throws {
        var activations = 0
        let (row, window) = mountedRow { activations += 1 }

        try sendClick(to: row)

        XCTAssertTrue(window.firstResponder === row)
        XCTAssertEqual(activations, 1)
    }

    func test_click_onAKeyboardOnlyRow_activatesAndLeavesFocusAlone() throws {
        var activations = 0
        let (row, window) = mountedRow(focusesOnClick: false) { activations += 1 }
        let focusHolder = FocusHolder(frame: NSRect(x: 0, y: 30, width: 10, height: 10))
        window.contentView?.addSubview(focusHolder)
        window.makeFirstResponder(focusHolder)

        try sendClick(to: row)

        XCTAssertTrue(window.firstResponder === focusHolder, "the click activates the row without taking focus")
        XCTAssertEqual(activations, 1)
        XCTAssertFalse(row.acceptsFirstResponder, "AppKit promotes a clicked view that accepts first responder")
    }

    func test_keyboardOnlyRow_takesKeyboardFocus_andKeepsIt() {
        let (row, window) = mountedRow(focusesOnClick: false)

        row.takeKeyboardFocus()

        XCTAssertTrue(window.firstResponder === row)
    }

    private final class FocusHolder: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    func test_return_andKeypadEnter_callOnReturn() {
        let (row, window) = mountedRow()
        var returns = 0
        row.onReturn = { returns += 1 }
        window.makeFirstResponder(row)

        window.sendEvent(key(36, in: window))
        window.sendEvent(key(76, [.function, .numericPad], in: window))

        XCTAssertEqual(returns, 2)
    }

    func test_escape_callsOnEscape() {
        let (row, window) = mountedRow()
        var escapes = 0
        row.onEscape = { escapes += 1 }
        window.makeFirstResponder(row)

        window.sendEvent(key(53, in: window))

        XCTAssertEqual(escapes, 1)
    }

    func test_modifiedEscape_doesNotCallOnEscape() {
        let (row, window) = mountedRow()
        var escapes = 0
        row.onEscape = { escapes += 1 }
        window.makeFirstResponder(row)

        for modifier in [NSEvent.ModifierFlags.command, .option, .control] {
            window.sendEvent(key(53, modifier, in: window))
        }

        XCTAssertEqual(escapes, 0, "only a bare Esc leaves, as only a bare Return activates")
    }

    func test_withoutCallbacks_returnAndEscapeReachTheNextResponder() {
        let (row, window) = mountedRow()
        let parent = KeyRecorder(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        window.contentView?.addSubview(parent)
        parent.addSubview(row)
        window.makeFirstResponder(row)

        window.sendEvent(key(36, in: window))
        window.sendEvent(key(53, in: window))

        XCTAssertEqual(parent.keyCodes, [36, 53], "a row with no callbacks leaves Return and Esc to its container")
    }

    func test_aHeldDownArrow_tapsThenRepeatsThenReleases() throws {
        let (row, window) = mountedRow()
        var taps = 0
        var repeats: [Int] = []
        var releases = 0
        row.onArrowDown = { taps += 1 }
        row.onArrowRepeat = { repeats.append($0) }
        row.onArrowRelease = { releases += 1 }
        window.makeFirstResponder(row)

        window.sendEvent(try TypedKey.arrowDown.event(in: window))
        window.sendEvent(try TypedKey.arrowDown.event(windowNumber: window.windowNumber, isARepeat: true))
        window.sendEvent(try TypedKey.arrowDown.release(in: window))

        XCTAssertEqual(taps, 1)
        XCTAssertEqual(repeats, [1])
        XCTAssertEqual(releases, 1)
    }

    func test_commandPressedDuringAHold_endsIt() throws {
        let (row, window) = mountedRow()
        var releases = 0
        row.onArrowRepeat = { _ in }
        row.onArrowRelease = { releases += 1 }
        window.makeFirstResponder(row)
        window.sendEvent(try TypedKey.arrowDown.event(windowNumber: window.windowNumber, isARepeat: true))

        window.sendEvent(try TypedKey.commandDown.event(in: window))

        XCTAssertEqual(releases, 1, "macOS withholds the arrow's keyUp while Command is held")
    }

    func test_aFlagsChangeWithoutCommand_leavesAHoldRunning() throws {
        let (row, window) = mountedRow()
        var releases = 0
        row.onArrowRepeat = { _ in }
        row.onArrowRelease = { releases += 1 }
        window.makeFirstResponder(row)
        window.sendEvent(try TypedKey.arrowDown.event(windowNumber: window.windowNumber, isARepeat: true))

        window.sendEvent(try TypedKey.commandUp.event(in: window))

        XCTAssertEqual(releases, 0)
    }

    private final class KeyRecorder: NSView {
        var keyCodes: [UInt16] = []
        override func keyDown(with event: NSEvent) { keyCodes.append(event.keyCode) }
    }

    private func key(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) -> NSEvent {
        let text = keyCode == 53 ? "\u{1b}" : "\r"
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: keyCode)!
    }

    private func mountedRow(
        focusesOnClick: Bool = true, onActivate: @escaping () -> Void = {}
    ) -> (NavRow, NSWindow) {
        let row = NavRow(title: "Terminal", focusesOnClick: focusesOnClick, onActivate: onActivate)
        row.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.addSubview(row)
        row.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        return (row, window)
    }
}
