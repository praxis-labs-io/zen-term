import AppKit
import XCTest

@testable import ZenTerm

final class ConfirmCardWindowTests: WindowTestCase {
    private final class Sink {
        var confirmed = 0
        var cancelled = 0
    }

    private var window: NSWindow?

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    func test_anUnfocusedStart_focusesNoButton() throws {
        let (card, _) = mount()

        card.focusInitialResponder()

        XCTAssertTrue(window?.firstResponder === card, "the card holds the keyboard itself")
        XCTAssertFalse(KeyboardFocus.isFocused(try XCTUnwrap(button(in: card, title: "Cancel")), in: window))
        XCTAssertFalse(KeyboardFocus.isFocused(try XCTUnwrap(button(in: card, title: "Remove")), in: window))
    }

    func test_anUnfocusedStart_returnAnswersNothing() throws {
        let (card, sink) = mount()
        card.focusInitialResponder()

        try send(key("\r", keyCode: 36))
        try send(key("\u{3}", keyCode: 76, flags: [.numericPad, .function]))

        XCTAssertEqual(sink.confirmed, 0, "a delete cannot be undone, so Return must not answer it")
        XCTAssertEqual(sink.cancelled, 0)
        XCTAssertTrue(window?.firstResponder === card)
    }

    func test_anUnfocusedStart_tabReachesCancel_andShiftTabTheConfirm() throws {
        let (card, sink) = mount()
        card.focusInitialResponder()

        try send(key("\t", keyCode: 48))
        XCTAssertTrue(KeyboardFocus.isFocused(try XCTUnwrap(button(in: card, title: "Cancel")), in: window))

        card.focusInitialResponder()
        try send(key("\u{19}", keyCode: 48, flags: .shift))
        let remove = try XCTUnwrap(button(in: card, title: "Remove"))
        XCTAssertTrue(KeyboardFocus.isFocused(remove, in: window))

        try send(key("\r", keyCode: 36))
        XCTAssertEqual(sink.confirmed, 1, "once the person moves onto it, Return answers")
    }

    func test_anUnfocusedStart_escCancels() throws {
        let (card, sink) = mount()
        card.focusInitialResponder()

        try send(escapeKey())

        XCTAssertEqual(sink.cancelled, 1)
        XCTAssertEqual(sink.confirmed, 0)
    }

    func test_aConfirmStart_focusesTheConfirmButton_andReturnAnswers() throws {
        let (card, sink) = mount(start: .onConfirm)

        card.focusInitialResponder()
        XCTAssertTrue(KeyboardFocus.isFocused(try XCTUnwrap(button(in: card, title: "Remove")), in: window))

        try send(key("\r", keyCode: 36))

        XCTAssertEqual(sink.confirmed, 1)
        XCTAssertEqual(sink.cancelled, 0)
    }

    func test_spaceOnTheFocusedConfirm_doesNothing() throws {
        let (card, sink) = mount()
        let remove = try focusRemove(in: card)

        remove.keyDown(with: try key(" ", keyCode: 49))

        XCTAssertEqual(sink.confirmed, 0)
        XCTAssertEqual(sink.cancelled, 0)
        XCTAssertTrue(KeyboardFocus.isFocused(remove, in: window))
    }

    func test_spaceOnTheFocusedCancel_cancels() throws {
        let (card, sink) = mount()
        card.focusInitialResponder()

        try XCTUnwrap(button(in: card, title: "Cancel")).keyDown(with: try key(" ", keyCode: 49))

        XCTAssertEqual(sink.cancelled, 1)
        XCTAssertEqual(sink.confirmed, 0)
    }

    func test_rightFromCancel_reachesRemove_andLeftReturns() throws {
        let (card, _) = mount()
        let remove = try focusRemove(in: card)
        XCTAssertTrue(KeyboardFocus.isFocused(remove, in: window))

        remove.keyDown(with: try arrowLeft())

        XCTAssertTrue(KeyboardFocus.isFocused(try XCTUnwrap(button(in: card, title: "Cancel")), in: window))
    }

    func test_clickingChecklistText_leavesFocusWhereItWas() throws {
        let card = mountChecklist([
            .init(mark: .lost, text: [.init(text: "Removing it loses 1 file", tone: .ink(.muted))], rows: [])
        ])
        card.focusInitialResponder()
        let text = try XCTUnwrap(
            descendants(of: card).compactMap { $0 as? NSTextField }.first {
                $0.stringValue == "Removing it loses 1 file"
            })

        let win = try XCTUnwrap(window)
        let point = text.convert(NSPoint(x: text.bounds.midX, y: text.bounds.midY), to: nil)
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        NSApp.postEvent(try click(.leftMouseUp), atStart: false)
        text.mouseDown(with: try click(.leftMouseDown))
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)

        XCTAssertTrue(window?.firstResponder === card)
    }

    private func mount(
        message: String = "feature/one has nothing uncommitted.", start: ConfirmPrompt.Start = .unfocused
    ) -> (card: ConfirmCard, sink: Sink) {
        let sink = Sink()
        let card = ConfirmCard(
            ConfirmPrompt(title: "Remove Worktree", body: .message(message), confirmLabel: "Remove", start: start),
            onCancel: { sink.cancelled += 1 },
            onConfirm: { sink.confirmed += 1 })
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(card)
        card.frame = win.contentView!.bounds
        win.contentView?.layoutSubtreeIfNeeded()
        window = win
        return (card, sink)
    }

    private func mountChecklist(_ items: [ConfirmCardChecklist.Item]) -> ConfirmCard {
        let card = ConfirmCard(
            ConfirmPrompt(title: "Remove Worktree", body: .checklist(items), confirmLabel: "Remove"),
            onCancel: {}, onConfirm: {})
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView?.addSubview(card)
        card.frame = win.contentView!.bounds
        win.contentView?.layoutSubtreeIfNeeded()
        window = win
        return card
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(in card: NSView, title: String) -> AppButton? {
        descendants(of: card).compactMap { $0 as? AppButton }.first { $0.title == title }
    }

    private func send(_ event: NSEvent) throws {
        try XCTUnwrap(window).sendEvent(event)
    }

    private func focusRemove(in card: ConfirmCard) throws -> AppButton {
        card.focusInitialResponder()
        try send(key("\t", keyCode: 48))
        try XCTUnwrap(button(in: card, title: "Cancel")).keyDown(with: try arrowRight())
        return try XCTUnwrap(button(in: card, title: "Remove"))
    }

    private func key(_ character: String, keyCode: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window?.windowNumber ?? 0,
                context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false,
                keyCode: keyCode))
    }

    private func escapeKey() throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window?.windowNumber ?? 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53))
    }

    private func arrowLeft() throws -> NSEvent { try arrow(NSLeftArrowFunctionKey, keyCode: 123) }

    private func arrowRight() throws -> NSEvent { try arrow(NSRightArrowFunctionKey, keyCode: 124) }

    private func arrow(_ function: Int, keyCode: UInt16) throws -> NSEvent {
        let character = String(UnicodeScalar(function)!)
        return try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: 0, windowNumber: 0, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode))
    }
}
