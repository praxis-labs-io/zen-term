import WebKit

/// Renders a Markdown file a web pane shows as plain text, in a content world of its own so the page's scripts never
/// see the renderer. The host supplies the parser, the code highlighter, the renderer and its stylesheet, which reads
/// the theme's `--zen-*` variables.
public struct PageMarkdown: Sendable {
    public let parser: String
    public let highlighter: String
    public let renderer: String
    public let stylesheet: String
    /// Reads Mermaid's source, called once per document that holds a `mermaid` block.
    public let mermaid: @Sendable () async -> String?

    /// `parser` defines `markdownit`; `highlighter` defines `Prism`, which runs only when called; `renderer` reads
    /// `zenMarkdownSetup`; `mermaid` answers the source that defines `mermaid`, or nil when it cannot be read.
    public init(
        parser: String, highlighter: String, renderer: String, stylesheet: String,
        mermaid: @escaping @Sendable () async -> String?
    ) {
        self.parser = parser
        self.highlighter = highlighter
        self.renderer = renderer
        self.stylesheet = stylesheet
        self.mermaid = mermaid
    }

    static let world = WKContentWorld.world(name: "markdown")

    static let marker = "zenMarkdownSetup"

    static let redraws = "globalThis.zenMarkdown?.redraw(); null"

    static let awaitsDiagrams = "await globalThis.zenMarkdown?.drawn(); return true;"

    static func names(_ url: URL) -> Bool { ["md", "markdown"].contains(url.pathExtension.lowercased()) }

    // A Markdown path a server answers with its own HTML keeps that page.
    static let rendersDocument = """
        /\\.(md|markdown)$/i.test(location.pathname)
            && ['text/plain', 'text/markdown', 'text/x-markdown'].includes(document.contentType)
        """

    var userScript: WKUserScript {
        let setup: [String: Any] = ["stylesheet": stylesheet]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = """
            if (\(Self.rendersDocument)) {
            globalThis.zenMarkdownSetup = \(json ?? "null");
            \(parser)
            globalThis.Prism = { manual: true, disableWorkerMessageHandler: true };
            \(highlighter)
            \(renderer)
            }
            """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world)
    }
}
