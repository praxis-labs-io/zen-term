import JavaScriptCore
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MarkdownCalloutTests {
    private func render(_ markdown: String) throws -> String {
        let renderer = try #require(MarkdownPage.renderer)
        let context = try #require(JSContext())
        context.setObject(markdown, forKeyedSubscript: "markdown" as NSString)
        context.evaluateScript(
            """
            const shown = {};
            const document = {
                head: { append() {} }, createElement: () => shown,
                body: { textContent: markdown, replaceChildren() {} },
            };
            globalThis.zenMarkdownSetup = { stylesheet: '' };
            """)
        context.evaluateScript(renderer.parser)
        context.evaluateScript(renderer.renderer)
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return try #require(context.evaluateScript("shown.innerHTML")?.toString())
    }

    @Test(arguments: [
        ("> [!NOTE]\n> Text", "note", "Note", "<p>Text</p>\n"),
        ("> [!warning]  \n> **Bold** text", "warning", "Warning", "<p><strong>Bold</strong> text</p>\n"),
        ("> [!TIP]\n>\n> - item", "tip", "Tip", "<ul>\n<li>item</li>\n</ul>\n"),
        ("> [!CAUTION]", "caution", "Caution", ""),
    ])
    func aMarkerAloneOnTheFirstLineTitlesTheQuote(
        _ markdown: String, _ kind: String, _ title: String, _ body: String
    ) throws {
        #expect(
            try render(markdown)
                == "<blockquote class=\"callout \(kind)\">\n<p class=\"callout-title\">\(title)</p>\n\(body)</blockquote>\n"
        )
    }

    @Test(arguments: [
        "> [!NOTE] Text", "> [!NOTE]**Text**", "> [!constructor]\n> Text", "> Text\n> [!NOTE]", "[!NOTE]\nText",
    ])
    func anyOtherQuoteKeepsItsText(_ markdown: String) throws {
        let html = try render(markdown)

        #expect(!html.contains("callout"))
        #expect(html.contains("[!"))
    }

    @Test func aCalloutInsideAnotherIsTitledToo() throws {
        let html = try render("> [!NOTE]\n> Outer\n>\n> > [!TIP]\n> > Inner")

        #expect(html.contains("callout note"))
        #expect(html.contains("callout tip"))
    }
}
