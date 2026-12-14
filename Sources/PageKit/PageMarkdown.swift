import WebKit

/// Renders a Markdown file a web pane shows as plain text, in a content world of its own so the page's scripts never
/// see the renderer. The host supplies the parser, the code highlighter, the renderer and its stylesheet, and the
/// theme as CSS variables.
public struct PageMarkdown: Sendable {
    public let parser: String
    public let highlighter: String
    public let renderer: String
    public let stylesheet: String

    /// `parser` defines `markdownit`; `highlighter` defines `Prism`, which runs only when called; `renderer` reads
    /// `zenMarkdownSetup` and defines `zenMarkdown.theme(values)`.
    public init(parser: String, highlighter: String, renderer: String, stylesheet: String) {
        self.parser = parser
        self.highlighter = highlighter
        self.renderer = renderer
        self.stylesheet = stylesheet
    }

    static let world = WKContentWorld.world(name: "markdown")

    static let marker = "zenMarkdownSetup"

    static func names(_ url: URL) -> Bool { ["md", "markdown"].contains(url.pathExtension.lowercased()) }

    // A Markdown path a server answers with its own HTML keeps that page.
    static let rendersDocument = """
        /\\.(md|markdown)$/i.test(location.pathname)
            && ['text/plain', 'text/markdown', 'text/x-markdown'].includes(document.contentType)
        """

    static let appliesTheme = "if (globalThis.zenMarkdown) zenMarkdown.theme(values);"

    func userScript(theme: [String: String]) -> WKUserScript {
        let setup: [String: Any] = ["stylesheet": stylesheet, "theme": theme]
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
