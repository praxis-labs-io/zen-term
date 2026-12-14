import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked)
struct GhosttyAccessibilityViewTests {
    @Test func hostViewIsAnAccessibleTextArea() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let isElement = view.isAccessibilityElement()
        let role = view.accessibilityRole()
        let help = view.accessibilityHelp()
        #expect(isElement)
        #expect(role == .textArea)
        #expect(help == "Terminal content area")
    }

    @Test func pointerLessViewAnswersEmpty() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let value = view.accessibilityValue() as? String
        let count = view.accessibilityNumberOfCharacters()
        let selected = view.accessibilitySelectedText()
        #expect(value == "")
        #expect(count == 0)
        #expect(selected == nil)
    }

    @Test func stringForRangeToleratesHostileRanges() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let notFound = view.accessibilityString(for: NSRange(location: NSNotFound, length: 1))
        let overflowing = view.accessibilityString(for: NSRange(location: 1, length: Int.max))
        let attributed = view.accessibilityAttributedString(for: NSRange(location: NSNotFound, length: 1))
        #expect(notFound == nil)
        #expect(overflowing == nil)
        #expect(attributed == nil)
    }
}
