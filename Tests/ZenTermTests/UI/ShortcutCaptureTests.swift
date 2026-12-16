import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ShortcutCaptureTests {
    private let keymap: [Chord: KeyInterceptor.ReservedChord] = [
        Chord(command: true, key: "t"): .newTab,
        Chord(command: true, shift: true, key: "="): .increaseFontSize,
    ]

    private func judge(
        _ key: TypedKey, ownAction: KeyInterceptor.ReservedChord? = nil
    ) throws -> ShortcutCapture.Verdict? {
        ShortcutCapture.judge(try key.event(), ownAction: ownAction, keymap: keymap)
    }

    private static let forwardDelete = "\u{F728}"

    @Test func aModifiedDelete_recordsAChord() throws {
        #expect(try judge(.chord("\u{7f}", .command, keyCode: 51)) == .accept(Chord(command: true, key: "⌫")))
        #expect(try judge(.optionBackspace) == .accept(Chord(option: true, key: "⌫")))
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

    @Test func anOccupiedChord_isRefused_namingItsOwner() throws {
        let expected = "⌘T is already bound to \(CommandCatalog.title(for: .newTab))."
        #expect(try judge(.chord("t", .command, keyCode: 17), ownAction: .closePane) == .refuse(expected))
        #expect(try judge(.chord("t", .command, keyCode: 17)) == .refuse(expected), "a new float owns no chord yet")
    }

    @Test func anOccupiedShiftedSymbol_isRefused() throws {
        let verdict = try judge(.chord("+", [.command, .shift], keyCode: 24), ownAction: .closePane)
        guard case .refuse = verdict else {
            Issue.record("⌘⇧+ folds onto ⌘⇧=, which Increase Font Size holds: \(String(describing: verdict))")
            return
        }
    }

    @Test func theActionsOwnChord_isAccepted() throws {
        #expect(
            try judge(.chord("t", .command, keyCode: 17), ownAction: .newTab) == .accept(Chord(command: true, key: "t"))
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
        #expect(heard == [.accept(Chord(command: true, option: true, key: "p"))])

        capture.end()
        #expect(!capturer.isArmed)
        #expect(host.subviews == [anchor], "ending takes the hint and its backdrop down")
    }
}
