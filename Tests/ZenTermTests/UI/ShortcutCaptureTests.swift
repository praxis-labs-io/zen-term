import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ShortcutCaptureTests {
    private let keymap: Keymap = [
        KeyChord(command: true, key: "t"): .command(.newTab),
        KeyChord(command: true, shift: true, key: "="): .command(.increaseFontSize),
    ]

    private func judge(
        _ key: TypedKey, ownAction: KeyAction? = nil
    ) throws -> ShortcutCapture.Verdict? {
        ShortcutCapture.judge(try key.event(), ownAction: ownAction, keymap: keymap)
    }

    private static let forwardDelete = "\u{F728}"

    @Test func aModifiedDelete_recordsAChord() throws {
        #expect(
            try judge(.chord("\u{7f}", .command, keyCode: 51)) == .accept(KeyChord(command: true, key: "backspace")))
        #expect(try judge(.optionBackspace) == .accept(KeyChord(option: true, key: "backspace")))
    }

    @Test func aPlainDelete_clears() throws {
        #expect(try judge(.backspace) == .clear)
    }

    @Test func forwardDelete_clearsWithOrWithoutModifiers() throws {
        #expect(try judge(.chord(Self.forwardDelete, .function, keyCode: 117)) == .clear)
        #expect(
            try judge(.chord(Self.forwardDelete, [.function, .option], keyCode: 117)) == .clear,
            "⌦ has no config name to record")
        #expect(try judge(.chord(Self.forwardDelete, [.function, .command], keyCode: 117)) == .clear)
    }

    @Test func aDelete_isRefused_whenTheShortcutIsRequired() throws {
        for key in [TypedKey.backspace, .chord(Self.forwardDelete, .function, keyCode: 117)] {
            let verdict = ShortcutCapture.judge(
                try key.event(), ownAction: nil, keymap: keymap, canRemove: false)
            #expect(verdict == .refuse("A tool float needs a shortcut."))
        }
    }

    @Test func aModifierPress_previewsItsGlyph() throws {
        #expect(try judge(.commandDown) == .preview("⌘"))
    }

    @Test func escape_cancels() throws {
        #expect(try judge(.escape) == .cancel)
    }

    @Test func aKeyWithNoModifier_isRefused() throws {
        #expect(try judge(.character("k")) == .refuse("Add at least one modifier (⌘ ⇧ ⌥ ⌃)."))
    }

    @Test func aKeyTheConfigCannotHold_isRefused() throws {
        #expect(
            try judge(.chord(" ", .option, keyCode: 49)) == .refuse("This key can't be a shortcut."),
            "a saved space reads back as no key")
    }

    @Test func anOccupiedChord_isPending_namingItsOwner() throws {
        #expect(
            try judge(.chord("t", .command, keyCode: 17), ownAction: .command(.closePane))
                == .conflict(KeyChord(command: true, key: "t"), .command(.newTab)))
    }

    @Test func aFloatCannotTakeACommandShortcut() throws {
        let chord = KeyChord(command: true, key: "t")
        for action: KeyAction? in [nil, .toggleFloat("external")] {
            #expect(
                try judge(.chord("t", .command, keyCode: 17), ownAction: action)
                    == .refuse(ShortcutCapture.takenMessage(chord, by: .command(.newTab))))
        }
    }

    @Test func return_takesAPendingChord() throws {
        let pending = (KeyChord(command: true, key: "t"), KeyAction.command(.newTab))
        #expect(
            try ShortcutCapture.judge(
                try TypedKey.returnKey.event(), ownAction: .command(.closePane), keymap: keymap, pending: pending)
                == .take(pending.0, pending.1))
    }

    @Test func aConfigToolFloat_staysRefused() throws {
        let owner: KeyAction = .toggleFloat("external")
        let chord = KeyChord(command: true, key: "t")
        #expect(
            ShortcutCapture.judge(
                try TypedKey.chord("t", .command, keyCode: 17).event(), ownAction: .command(.closePane),
                keymap: [chord: owner]) == .refuse(ShortcutCapture.takenMessage(chord, by: owner)))
    }

    @Test func anOccupiedShiftedSymbol_isPending() throws {
        let verdict = try judge(.chord("+", [.command, .shift], keyCode: 24), ownAction: .command(.closePane))
        #expect(
            verdict
                == .conflict(
                    KeyChord(command: true, shift: true, key: "="), .command(.increaseFontSize)))
    }

    @Test func theActionsOwnChord_isAccepted() throws {
        #expect(
            try judge(.chord("t", .command, keyCode: 17), ownAction: .command(.newTab))
                == .accept(KeyChord(command: true, key: "t"))
        )
    }

    @Test func aRefusal_staysArmed_returnsTheInputToListening_andIsNotForwarded() throws {
        let capturer = FakeKeybindCapturer()
        let capture = ShortcutCapture(capturer: capturer)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let anchor = NSView(frame: NSRect(x: 20, y: 20, width: 80, height: 20))
        host.addSubview(anchor)
        var heard: [ShortcutCapture.Verdict] = []
        capture.begin(over: host, near: anchor, ownAction: nil, onDismiss: {}, onVerdict: { heard.append($0) })

        capturer.feed(try TypedKey.character("k").event())

        #expect(capturer.isArmed)
        #expect(capture.bubble?.previewedChordForTesting == nil, "back to Press keys…, not on what was refused")
        #expect(heard.isEmpty)

        capturer.feed(try TypedKey.chord("p", [.command, .option], keyCode: 35).event())
        #expect(heard == [.accept(KeyChord(command: true, option: true, key: "p"))])

        capture.end()
        #expect(!capturer.isArmed)
        #expect(host.subviews == [anchor], "ending takes the hint and its backdrop down")
    }
}
