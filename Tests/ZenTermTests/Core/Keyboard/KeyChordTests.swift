import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct KeyChordTests {
    private func press(_ flags: NSEvent.ModifierFlags, _ typed: String, code: UInt16 = 200) throws -> KeyChord? {
        KeyChord(event: try TypedKey.chord(typed, flags, keyCode: code).event())
    }

    @Test func aChordDrawsItsModifiersInOrderAndANamedKeyAsItsGlyph() {
        #expect(
            KeyChord(command: true, shift: true, option: true, control: true, key: "a").displayGlyph == "⌘⇧⌥⌃A")
        #expect(KeyChord(command: true, shift: true, key: "|").displayGlyph == "⌘⇧\\")
        #expect(KeyChord(command: true, key: "home").displayGlyph == "⌘↖")
        #expect(Modifiers([.shift, .option]).glyphs == "⇧⌥")
        #expect(Modifiers([]).glyphs == "")
    }

    @Test func everyDefaultReadsBackFromItsConfigSpelling() {
        for chord in DefaultShortcuts.map.keys {
            #expect(KeyChord.parse(chord.configToken) == chord, "\(chord.configToken)")
        }
    }

    @Test func aShiftedSymbolIsItsKeyOnlyWithShiftHeld() throws {
        let plus = try #require(try press([.command, .shift], "+", code: 24))
        #expect(plus == KeyChord(command: true, shift: true, key: "="))
        #expect(DefaultShortcuts.map[plus] == .command(.increaseFontSize))
        #expect(try press([.command, .shift], "|") == KeyChord.parse("cmd+shift+\\"))

        let underscore = try #require(try press(.command, "_"))
        #expect(underscore == KeyChord.parse("cmd+_"), "a layout can type it unshifted")
        #expect(!underscore.modifiers.shift)
        #expect(try press(.command, "+")?.configToken == "cmd+plus")
    }

    @Test func aKeyThatTypesNothingReadableIsNamedByItsCode() throws {
        for (code, typed, name) in [
            (123, "\u{F702}", "left"), (126, "\u{F700}", "up"), (36, "\r", "enter"), (48, "\t", "tab"),
            (51, "\u{7F}", "backspace"), (115, "\u{F729}", "home"), (121, "\u{F72D}", "page_down"),
        ] as [(UInt16, String, String)] {
            let pressed = try #require(try press([.command, .numericPad, .function], typed, code: code))
            #expect(pressed == KeyChord.parse("cmd+\(name)"), "\(name)")
            #expect(pressed.namedKeyCode == code)
        }
    }

    @Test func anAccentedKeyMatchesHoweverItIsComposed() throws {
        let composed = try #require(KeyChord.parse("cmd+\u{E9}"))
        #expect(KeyChord.parse("cmd+e\u{301}")?.key.unicodeScalars.count == 1)
        for typed in ["\u{E9}", "e\u{301}", "\u{C9}"] {
            #expect(try press(.command, typed)?.key.unicodeScalars.elementsEqual(composed.key.unicodeScalars) == true)
        }
    }

    @Test func aPressAndAConfigLineAgreeOnCase() {
        #expect(KeyChord(command: true, key: "G") == KeyChord.parse("cmd+g"))
    }
}
