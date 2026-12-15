import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct TerminalLinkTextTests {
    @Test func aLinkWithNothingHiddenReadsUnchanged() {
        let link = "https://exämple.com/路径?q=🙂#top"

        #expect(TerminalLinkText.revealed(link) == link)
        #expect(!TerminalLinkText.hasHiddenCharacters(link))
    }

    @Test(arguments: [
        ("a\u{202E}b", "a\\u{202E}b"),
        ("a\u{2066}b\u{2069}", "a\\u{2066}b\\u{2069}"),
        ("a\u{200B}b", "a\\u{200B}b"),
        ("a\u{200F}b", "a\\u{200F}b"),
        ("a\u{FEFF}b", "a\\u{FEFF}b"),
        ("a\nb\r", "a\\u{A}b\\u{D}"),
        ("a\u{2028}b", "a\\u{2028}b"),
        ("a\u{85}b", "a\\u{85}b"),
        ("a\u{AD}b", "a\\u{AD}b"),
        ("a\u{34F}b", "a\\u{34F}b"),
        ("a\u{3164}b", "a\\u{3164}b"),
        ("a\u{FE0F}b", "a\\u{FE0F}b"),
        ("a\u{E0041}b", "a\\u{E0041}b"),
    ])
    func eachHiddenCharacterIsWrittenOut(_ link: String, _ shown: String) {
        #expect(TerminalLinkText.revealed(link) == shown)
        #expect(TerminalLinkText.hasHiddenCharacters(link))
    }
}
