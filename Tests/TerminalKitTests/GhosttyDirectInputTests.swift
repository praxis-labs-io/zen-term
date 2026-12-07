import AppKit
import GhosttyKit
import XCTest
import ZenTermTestSupport

@testable import TerminalKit

// A surface with its own pty has no write callback, so each libghostty input call site has to mark it.
final class GhosttyDirectInputTests: XCTestCase {
    private var window: NSWindow!
    private var surface: GhosttySurface!

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDownWithError() throws {
        surface?.view.removeFromSuperview()
        surface?.terminate()
        surface = nil
        window.close()
        window = nil
        MainActor.assumeIsolated { resetCurrentEvent() }
        try super.tearDownWithError()
    }

    private func started(
        _ script: String = "echo READY; exec cat", takingNoInput: Bool = true
    ) throws -> GhosttySurface {
        let surface = GhosttySurface()
        self.surface = surface
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try XCTSkipUnless(surface.isStarted, "ghostty_surface_new failed")
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.focus()
        surface.setFocused(true)
        XCTAssertTrue(
            waitFor { surface.text(lastLines: 100)?.contains("READY") == true }, "the program never started")
        if takingNoInput { XCTAssertFalse(surface.hasTakenInput, "starting, focus or output counted as input") }
        return surface
    }

    private func waitFor(_ timeout: TimeInterval = 10, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    private func keyDown(_ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    private func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func test_focusChangesPointerMovementAndAModifierAloneAreNotInput() throws {
        let surface = try started()

        surface.setFocused(false)
        surface.setFocused(true)
        surface.view.mouseMoved(with: try mouse(.mouseMoved))
        let commandDown = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: 0x100008),
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
        window.sendEvent(commandDown)
        surface.modifiersDidChange(commandDown)

        XCTAssertFalse(surface.hasTakenInput)
    }

    func test_aTypedCharacterIsInput() throws {
        let surface = try started()
        window.sendEvent(try keyDown("a", keyCode: 0))
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aKeyWithNoTextIsInput() throws {
        let surface = try started()
        window.sendEvent(try keyDown("\u{F700}", keyCode: 126, [.function, .numericPad]))
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aSoftNewlineIsInput() throws {
        let surface = try started()
        window.sendEvent(try keyDown("\r", keyCode: 36, .shift))
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_textFromAnInputMethodIsInput() throws {
        let surface = try started()
        let host = try XCTUnwrap(surface.view as? GhosttyHostView)
        let current = try XCTUnwrap(
            NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0))
        NSApp.postEvent(current, atStart: true)
        _ = NSApp.nextEvent(
            matching: .applicationDefined, until: Date().addingTimeInterval(2), inMode: .default, dequeue: true)
        try XCTSkipIf(NSApp.currentEvent == nil, "no current event to insert text under")
        host.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aPasteIsInput() throws {
        let surface = try started()
        surface.paste("x")
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aPressedKeyIsInput() throws {
        let surface = try started()
        surface.press(TerminalKey(keyCode: 0, modifiers: [], unshiftedCodepoint: 97))
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_aSubmitIsInput() throws {
        let surface = try started()
        surface.submit()
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_pastingTheScreenFileIsInput() throws {
        let surface = try started()
        surface.writeScreenToFile(.paste)
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_clearingTheScreenIsInput() throws {
        let surface = try started()
        surface.clearScreen()
        XCTAssertTrue(surface.hasTakenInput)
    }

    func test_scrollingSearchingAndFontSizeAreNotInput() throws {
        let surface = try started()

        surface.setFontSize(15)
        surface.scroll(.top)
        surface.scroll(.bottom)
        surface.search("READY")
        surface.stepSearch(.next)
        surface.endSearch()
        surface.selectAll()
        surface.writeScreenToFile(.copy)

        XCTAssertFalse(surface.hasTakenInput)
    }

    func test_eachMouseButtonIsInput() throws {
        for (down, press) in [
            (NSEvent.EventType.leftMouseDown, { (view: NSView, event: NSEvent) in view.mouseDown(with: event) }),
            (.rightMouseDown, { $0.rightMouseDown(with: $1) }),
            (.otherMouseDown, { $0.otherMouseDown(with: $1) }),
        ] {
            let surface = try started()
            press(surface.view, try mouse(down))
            XCTAssertTrue(surface.hasTakenInput, "\(down.rawValue)")
            surface.view.removeFromSuperview()
            surface.terminate()
        }
    }

    func test_eachMouseButtonReleaseIsInput() throws {
        for (up, release) in [
            (NSEvent.EventType.leftMouseUp, { (view: NSView, event: NSEvent) in view.mouseUp(with: event) }),
            (.rightMouseUp, { $0.rightMouseUp(with: $1) }),
            (.otherMouseUp, { $0.otherMouseUp(with: $1) }),
        ] {
            let surface = try started()
            release(surface.view, try mouse(up))
            XCTAssertTrue(surface.hasTakenInput, "\(up.rawValue)")
            surface.view.removeFromSuperview()
            surface.terminate()
        }
    }

    private func withClipboard(_ text: String, _ body: () throws -> Void) rethrows {
        let pasteboard = NSPasteboard.general
        let held = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let held { pasteboard.setString(held, forType: .string) }
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        try body()
    }

    func test_aPasteLibghosttyReadsFromTheClipboardIsInput() throws {
        let surface = try started()
        let action = "paste_from_clipboard"

        withClipboard("x") {
            _ = action.withCString { ghostty_surface_binding_action(surface.surfacePtr, $0, UInt(action.utf8.count)) }
            XCTAssertTrue(waitFor(2) { surface.hasTakenInput })
        }
    }

    func test_aClipboardReadAProgramAsksForIsInput() throws {
        try withClipboard("x") {
            let surface = try started("printf '\\033]52;c;?\\007'; echo READY; exec cat", takingNoInput: false)
            XCTAssertTrue(waitFor(2) { surface.hasTakenInput })
        }
    }
}
