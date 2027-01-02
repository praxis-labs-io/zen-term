import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

// Which chords KeyInterceptor hands back to a focused text view, and which still fire their action.
@Suite(.leakChecked)
@MainActor
final class TextEditingChordRoutingTests {
    private var firstResponder: NSResponder?
    private var fired: [KeyAction] = []

    private func interceptor(inRepoPicker: Bool = false) -> KeyInterceptor {
        let keys = KeyInterceptor.passingTextEdits(to: { [unowned self] in firstResponder }, inRepoPicker: inRepoPicker)
        keys.onKeyAction = { [unowned self] in fired.append($0) }
        return keys
    }

    private static let commandReturn = TypedKey.chord("\r", .command, keyCode: 36)
    private static let commandShiftReturn = TypedKey.chord("\r", [.command, .shift], keyCode: 36)
    private static let commandShiftUp = TypedKey.chord(
        "\u{F700}", [.command, .shift, .function, .numericPad], keyCode: 126)
    private static let commandShiftDown = TypedKey.chord(
        "\u{F701}", [.command, .shift, .function, .numericPad], keyCode: 125)

    @Test func anUnrelatedChordStillFiresOverAFocusedTextView() throws {
        firstResponder = NSTextView()

        #expect(interceptor().route(try TypedKey.chord("t", .command, keyCode: 17).event()) == nil)
        #expect(fired == [.command(.newTab)])
    }

    @Test func commandReturnReachesTheComposersOwnDecoder() throws {
        firstResponder = NSTextView()
        let event = try Self.commandReturn.event()

        #expect(interceptor().route(event) === event, "the guard has to hand the real event back")
        #expect(fired == [], "and Split Best Fit must not have run behind it")
    }

    @Test func commandShiftReturnReachesItAsWell() throws {
        firstResponder = NSTextView()
        let event = try Self.commandShiftReturn.event()

        #expect(interceptor().route(event) === event)
        #expect(fired == [])
    }

    @Test func theReturnChordsFireTheWindowActionsWhenNoTextViewHasTheKeyboard() throws {
        let keys = interceptor()

        #expect(keys.route(try Self.commandReturn.event()) == nil)
        #expect(keys.route(try Self.commandShiftReturn.event()) == nil)
        #expect(fired == [.command(.splitBestFit), .command(.toggleFocusMode)])
    }

    @Test func commandShiftDeleteInThePickersField_removesTheWorktree() throws {
        firstResponder = NSTextView()

        let routed = interceptor(inRepoPicker: true).route(
            try TypedKey.chord("\u{7f}", [.command, .shift], keyCode: 51).event())

        #expect(routed == nil, "the field must not get the event")
        #expect(fired == [.command(.removeWorktree)])
    }

    @Test func theArrowsFireThePromptJumpWhenNoTextViewHasTheKeyboard() throws {
        let keys = interceptor()

        #expect(keys.route(try Self.commandShiftUp.event()) == nil)
        #expect(keys.route(try Self.commandShiftDown.event()) == nil)
        #expect(fired == [.command(.jumpToPreviousPrompt), .command(.jumpToNextPrompt)])
    }

    @Test func theArrowsAreOwnedByATextViewAndNotByAnythingElse() {
        let up = KeyChord(command: true, shift: true, key: "up")

        #expect(TextEditingChords.owns(up, firstResponder: NSTextView()))
        #expect(!TextEditingChords.owns(up, firstResponder: NSView()))
        #expect(!TextEditingChords.owns(up, firstResponder: nil))
    }

    @Test func commandAIsNotTreatedAsATextViewChord() {
        #expect(!TextEditingChords.owns(KeyChord(command: true, key: "a"), firstResponder: NSTextView()))
        #expect(DefaultShortcuts.map[KeyChord(command: true, key: "a")] == nil)
    }
}
