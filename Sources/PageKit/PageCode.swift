import WebKit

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
    static func mayShow(_ url: URL) -> Bool {
        !url.hasDirectoryPath && !["html", "htm"].contains(url.pathExtension.lowercased()) && !PageMarkdown.names(url)
            && !PageTable.names(url)
    }

    static let world = WKContentWorld.world(name: "code")

    static let marker = "zenCodeSetup"

    // In characters. Past the first a file takes no colors, and past the second no numbers.
    static let maxColored = 500_000
    static let maxNumbered = 2_000_000

    static let showsCode = """
        ['text/plain', 'text/css', 'text/javascript', 'application/json'].includes(document.contentType)
            && !(\(PageMarkdown.rendersDocument))
        """

    var userScript: WKUserScript {
        let setup: [String: Any] = [
            "stylesheet": stylesheet, "maxColored": Self.maxColored, "maxNumbered": Self.maxNumbered,
        ]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = """
            if (\(Self.showsCode)) {
            globalThis.\(Self.marker) = \(json ?? "null");
            globalThis.Prism = { manual: true, disableWorkerMessageHandler: true };
            \(highlighter)
            \(renderer)
            }
            """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world)
    }
}
