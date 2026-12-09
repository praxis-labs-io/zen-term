import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class TextEditingChordsTests: WindowTestCase {
    private var window: NSWindow!
    private var view: NSTextView!

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 180))
        view.string = "line one\nline two\nline three"
        window.contentView?.addSubview(view)
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDownWithError() throws {
        window = nil
        view = nil
        try super.tearDownWithError()
    }

    private func interceptor(inRepoPicker: Bool = false) -> KeyInterceptor {
        let keys = KeyInterceptor()
        keys.passThroughGuard = { [weak self] chord, action in
            TextEditingChords.owns(chord, firstResponder: self?.window.firstResponder)
                || inRepoPicker
                    && PickerChordGuard.shouldPassThrough(
                        action: action, repoPickerIsOpen: true, sidebarHasFocus: false)
        }
        return keys
    }

    func test_commandShiftUpExtendsTheSelectionToTheStartOfTheDocument() throws {
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 14, length: 0))
        let keys = interceptor()
        var fired: [KeyInterceptor.ReservedChord] = []
        keys.onReservedChord = { fired.append($0) }

        let event = try TypedKey.chord("\u{F700}", [.command, .shift, .function, .numericPad], keyCode: 126)
            .event(in: window)
        XCTAssertIdentical(keys.route(event), event, "the guard has to hand the real event back")
        view.keyDown(with: event)

        XCTAssertEqual(
            view.selectedRange(), NSRange(location: 0, length: 14),
            "the text view did not extend its selection, so the chord is still being eaten")
        XCTAssertEqual(fired, [], "and the prompt jump must not have run behind it")
    }

    func test_optionDeleteInThePickersField_deletesAWordAndRemovesNothing() throws {
        view.string = "zen term"
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 8, length: 0))
        let keys = interceptor(inRepoPicker: true)
        var fired: [KeyInterceptor.ReservedChord] = []
        keys.onReservedChord = { fired.append($0) }

        let event = try TypedKey.optionBackspace.event(in: window)
        XCTAssertIdentical(keys.route(event), event, "the field has to get the real event")
        view.keyDown(with: event)

        XCTAssertEqual(fired, [], "⌥⌫ while filtering must not raise the remove confirm")
        XCTAssertEqual(view.string, "zen ")
    }
}
