import XCTest

@testable import TerminalKit

final class GhosttyShellQuoteTests: XCTestCase {
    func test_plainWordRoundTrips() {
        XCTAssertEqual(GhosttyShellWord.quote("lazygit"), "\"lazygit\"")
    }

    func test_spacesAndMetacharactersStayOneWord() {
        XCTAssertEqual(
            GhosttyShellWord.quote("lazygit; exec /bin/zsh -l -i"),
            "\"lazygit; exec /bin/zsh -l -i\"")
    }

    func test_doubleQuoteSpecialsAreEscaped() {
        XCTAssertEqual(
            GhosttyShellWord.quote(#"say "$USER" `id` \n"#),
            #""say \"\$USER\" \`id\` \\n""#)
    }

    func test_quotedArg0StripsToBareShellName() {
        XCTAssertEqual(GhosttyShellWord.quote("zsh"), "\"zsh\"")
        XCTAssertFalse(GhosttyShellWord.quote("zsh").contains("'"))
    }

    func test_quotedJoinKeepsEachArgumentOneWord() {
        let args = ["-l", "-i", "-c", "lazygit; exec /bin/zsh -l -i", "it's"]

        XCTAssertEqual(
            args.map(GhosttyShellWord.quote).joined(separator: " "),
            #""-l" "-i" "-c" "lazygit; exec /bin/zsh -l -i" "it's""#)
    }
}
