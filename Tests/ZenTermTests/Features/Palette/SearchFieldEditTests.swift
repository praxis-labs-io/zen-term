import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct SearchFieldEditTests {
    struct Case {
        let text: String
        let range: NSRange
        let replacement: String
        var menuOpen = false
        let expected: SearchFieldEdit
    }

    @Test(arguments: [
        Case(text: "", range: NSRange(location: 0, length: 0), replacement: " ", expected: .ignored),
        Case(text: "foo", range: NSRange(location: 0, length: 0), replacement: " ", expected: .ignored),
        Case(text: "foo", range: NSRange(location: 0, length: 3), replacement: " ", expected: .ignored),
        Case(text: "", range: NSRange(location: 0, length: 0), replacement: "\u{3000}", expected: .ignored),
        Case(text: "foo", range: NSRange(location: 3, length: 0), replacement: " ", expected: .asProposed),
        Case(text: "foo", range: NSRange(location: 3, length: 0), replacement: " ", menuOpen: true, expected: .ignored),
        Case(
            text: "foo", range: NSRange(location: 3, length: 0), replacement: "d", menuOpen: true,
            expected: .asProposed),
        Case(
            text: "", range: NSRange(location: 0, length: 0), replacement: "  foo bar",
            expected: .replaced(NSRange(location: 0, length: 0), "foo bar")),
        Case(
            text: "foo bar", range: NSRange(location: 0, length: 3), replacement: "",
            expected: .replaced(NSRange(location: 0, length: 4), "")),
        Case(text: "foo bar", range: NSRange(location: 4, length: 3), replacement: "", expected: .asProposed),
        Case(text: "foo", range: NSRange(location: 0, length: 3), replacement: "", expected: .asProposed),
    ])
    func aQueryNeverStartsWithASpace(_ edit: Case) {
        #expect(
            SearchFieldEdit.deciding(
                edit.replacement, over: edit.range, of: edit.text, ignoresSpaces: edit.menuOpen) == edit.expected)
    }
}
