import Foundation
import Sparkle
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ReleaseFeedTests {
    private nonisolated static let githubLink = "https://github.com/praxis-labs-io/zen-term/releases/tag/v2.1.0"

    private func release(
        _ description: String, highlights: String? = nil, version: String? = "2.1.0", link: String? = githubLink
    ) throws -> AppUpdate.Release {
        let metadata = highlights.map { "<zenTermHighlights>\($0)</zenTermHighlights>" } ?? ""
        let shortVersion =
            version.map { "<sparkle:shortVersionString>\($0)</sparkle:shortVersionString>" } ?? ""
        let notesLink = link.map { "<sparkle:releaseNotesLink>\($0)</sparkle:releaseNotesLink>" } ?? ""
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <title>ZenTerm</title>
                <item>
                  <title>ZenTerm</title>
                  <sparkle:version>4321</sparkle:version>
                  \(shortVersion)
                  \(notesLink)
                  \(metadata)
                  <description><![CDATA[
            \(description)
            ]]></description>
                  <enclosure url="https://example.com/ZenTerm.dmg" length="1" type="application/octet-stream" />
                </item>
              </channel>
            </rss>
            """
        return ReleaseFeed.release(from: try SparkleFeedReader.item(in: xml))
    }

    private func bullets(_ count: Int) -> String {
        (1...count).map { "- Title \($0): Sentence \($0)." }.joined(separator: "\n")
    }

    private func marks(_ count: Int) -> String {
        "v1:" + Array(repeating: "globe", count: count).joined(separator: ",")
    }

    @Test func aStructuredFeed_givesTitlesSentencesAndMarksInOrder() throws {
        let notes = try release(
            """
            - Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window.
            - Open pages beside your terminal: Keep a site, a local dev server or a file in a pane, drawer or float.
            - Make the palette yours: Favorite commands and change their shortcuts in the command palette.
            """, highlights: "v1:server,globe,terminal"
        ).notes

        #expect(
            notes == [
                .highlight(
                    title: "Work on Linux over SSH",
                    sentence: "Open a Linux machine's workspaces, panes and agents in this window.", mark: .server),
                .highlight(
                    title: "Open pages beside your terminal",
                    sentence: "Keep a site, a local dev server or a file in a pane, drawer or float.", mark: .globe),
                .highlight(
                    title: "Make the palette yours",
                    sentence: "Favorite commands and change their shortcuts in the command palette.", mark: .terminal),
            ])
    }

    @Test func anOldFeed_keepsItsBulletsWhole_evenWithColons() throws {
        let notes = try release("- Fixed: a tab switch strands no cursor\n* Double-click a tab to rename it").notes

        #expect(notes == [.plain("Fixed: a tab switch strands no cursor"), .plain("Double-click a tab to rename it")])
    }

    @Test(arguments: ["", "v1", "v1:", "v2:server,globe", "v10:server,globe", "server,globe", "v1:server", "v1:a,b,c"])
    func metadataThatDoesNotFit_leavesTheWholeListPlain(_ highlights: String) throws {
        let notes = try release("- One: First.\n- Two: Second.", highlights: highlights).notes

        #expect(notes == [.plain("One: First."), .plain("Two: Second.")])
    }

    @Test func anUnknownOrEmptyMark_isTheTerminal() throws {
        let notes = try release(
            "- A: One.\n- B: Two.\n- C: Three.", highlights: "v1:../../etc/passwd,, key-round "
        ).notes

        #expect(
            notes == [
                .highlight(title: "A", sentence: "One.", mark: .terminal),
                .highlight(title: "B", sentence: "Two.", mark: .terminal),
                .highlight(title: "C", sentence: "Three.", mark: .keyRound),
            ])
    }

    @Test func everyMark_hasABundledIcon() {
        for mark in ReleaseNote.Mark.allCases {
            let url = ZenTermResources.bundle.url(
                forResource: mark.rawValue, withExtension: "svg", subdirectory: "Resources")
            #expect(url != nil, "\(mark.rawValue)")
        }
    }

    @Test func aHighlight_splitsAtTheFirstColonAndSpace_only() throws {
        let notes = try release(
            """
            - Ports like localhost:3000 open: Click one: it opens in a page.
            - No sentence:
            - Nothing to split
            """, highlights: "v1:globe,server,server"
        ).notes

        #expect(
            notes == [
                .highlight(
                    title: "Ports like localhost:3000 open", sentence: "Click one: it opens in a page.", mark: .globe),
                .plain("No sentence:"),
                .plain("Nothing to split"),
            ])
    }

    @Test func markup_staysPlainText() throws {
        let notes = try release("- **Bold** <b>title</b>: [Link](https://example.com)", highlights: "v1:globe").notes

        #expect(
            notes == [
                .highlight(title: "**Bold** <b>title</b>", sentence: "[Link](https://example.com)", mark: .globe)
            ])
    }

    @Test func aList_stopsAtSixNotes_andItsMarksCountEveryBullet() throws {
        let structured = try release(bullets(7), highlights: marks(7)).notes
        #expect(structured.count == 6)
        #expect(structured.last == .highlight(title: "Title 6", sentence: "Sentence 6.", mark: .globe))

        let mismatched = try release(bullets(7), highlights: marks(6)).notes
        #expect(mismatched.count == 6)
        #expect(mismatched.last == .plain("Title 6: Sentence 6."))
    }

    @Test func aDescriptionWithNoBullets_hasNoNotes() throws {
        #expect(try release("", highlights: "v1:server").notes == [])
        #expect(try release("## Requirements\nmacOS 15 or later.\n- \n*  ").notes == [])
    }

    @Test func blankLinesAndProse_areNotNotes() throws {
        #expect(try release("## New\n\n- One\n  \nProse.\n- \n- Two").notes == [.plain("One"), .plain("Two")])
    }

    @Test(arguments: [githubLink, "https://zenterm.io/releases#v2.1.0", nil])
    func theLink_isTheOfferedVersionOnTheSite(_ link: String?) throws {
        let release = try release("- One", link: link)

        #expect(release.version == "2.1.0")
        #expect(release.notesURL?.absoluteString == "https://zenterm.io/releases#v2.1.0")
    }

    @Test func anItemWithOnlyABuildNumber_hasNoLink() throws {
        let release = try release("- One", version: nil)

        #expect(release.version == "4321", "premise: Sparkle falls back to the build number")
        #expect(release.notesURL == nil)
    }
}
