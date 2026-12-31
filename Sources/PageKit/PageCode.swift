import WebKit
import ZenTermCore

/// Numbers and colors a text file a page shows, in a content world of its own so the page's scripts never see it. The
/// host supplies the highlighter, the renderer and its stylesheet, which reads the theme's `--zen-*` variables.
public struct PageCode: Sendable {
    public let highlighter: String
    public let renderer: String
    public let stylesheet: String

    /// `highlighter` defines `Prism`, which runs only when called; `renderer` reads `zenCodeSetup`.
    public init(highlighter: String, renderer: String, stylesheet: String) {
        self.highlighter = highlighter
        self.renderer = renderer
        self.stylesheet = stylesheet
    }

    /// `file` with the place that brings line `line` into view, when a page shows it as text.
    public static func place(of file: URL, atLine line: Int) -> URL {
        var parts = URLComponents(url: file, resolvingAgainstBaseURL: true)
        parts?.fragment = "L\(line)"
        return parts?.url ?? file
    }

    // Whether the file at `url` may be sent as text, so a page of HTML, Markdown or a table carries no second renderer.
    static func mayShow(_ url: URL) -> Bool { pageMayShowCode(path: url.path(percentEncoded: false)) }

    static let world = WKContentWorld.world(name: "code")

    var userScript: WKUserScript {
        let files = PageRendererFiles(parser: nil, highlighter: highlighter, renderer: renderer, stylesheet: stylesheet)
        return WKUserScript(
            source: pageRendererScript(renderer: .code, files: files), injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: Self.world)
    }
}
