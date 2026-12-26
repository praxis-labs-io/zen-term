import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct FieldBoxTests {
    @Test func arrowFlagsAreNotModifiers() throws {
        let event = try TypedKey.arrowLeft.event()
        #expect(FieldBox.shouldRoutePlainArrow(event: event, hasMarkedText: false))
    }

    @Test func reservableModifiersKeepArrowEditing() throws {
        for modifier in [NSEvent.ModifierFlags.shift, .option, .control, .command] {
            let event = try TypedKey.chord(
                "\u{F702}", [.function, .numericPad, modifier], keyCode: 123
            ).event()
            #expect(
                !FieldBox.shouldRoutePlainArrow(event: event, hasMarkedText: false))
        }
    }

    @Test func markedTextKeepsArrowEditing() throws {
        let event = try TypedKey.arrowLeft.event()
        #expect(!FieldBox.shouldRoutePlainArrow(event: event, hasMarkedText: true))
    }
}
