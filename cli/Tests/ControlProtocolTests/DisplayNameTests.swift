import ControlProtocol
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct DisplayNameTests {
    @Test(arguments: ["a\nb", "a\r\nb", "a\tb", "a\u{0}\u{1B}\u{7F}b", "a\u{85}b", "a\u{2028}\u{2029}b"])
    func eachRunOfControlCharactersBecomesOneSpace(_ text: String) {
        #expect(DisplayName.singleLine(text) == "a b")
    }

    @Test(arguments: ["Repro Page", "a  b", " padded ", "👩‍💻 café e\u{301}", "نمی‌خواهم", "日本語　全角"])
    func anOrdinaryNameIsUnchanged(_ text: String) {
        #expect(Array(DisplayName.singleLine(text).unicodeScalars) == Array(text.unicodeScalars))
    }
}
