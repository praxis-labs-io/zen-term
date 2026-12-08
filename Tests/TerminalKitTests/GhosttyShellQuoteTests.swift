import XCTest

@testable import TerminalKit

final class GhosttyShellQuoteTests: XCTestCase {
    func test_plainWordRoundTrips() {
        XCTAssertEqual(GhosttySurface.shellWordQuote("lazygit"), "\"lazygit\"")
    }

    func test_spacesAndMetacharactersStayOneWord() {
        XCTAssertEqual(
            GhosttySurface.shellWordQuote("lazygit; exec /bin/zsh -l -i"),
            "\"lazygit; exec /bin/zsh -l -i\"")
    }

    func test_doubleQuoteSpecialsAreEscaped() {
        XCTAssertEqual(
            GhosttySurface.shellWordQuote(#"say "$USER" `id` \n"#),
            #""say \"\$USER\" \`id\` \\n""#)
    }

    func test_quotedArg0StripsToBareShellName() {
        XCTAssertEqual(GhosttySurface.shellWordQuote("zsh"), "\"zsh\"")
        XCTAssertFalse(GhosttySurface.shellWordQuote("zsh").contains("'"))
    }

    func test_quotedJoinKeepsEachArgumentOneWord() {
        let args = ["-l", "-i", "-c", "lazygit; exec /bin/zsh -l -i", "it's"]

        XCTAssertEqual(
            args.map(GhosttySurface.shellWordQuote).joined(separator: " "),
            #""-l" "-i" "-c" "lazygit; exec /bin/zsh -l -i" "it's""#)
    }
}
