import WebKit
import ZenTermCore

/// Shows a CSV or TSV file a page loads as a table, in a content world of its own so the page's scripts never see it. The
/// host supplies the renderer and its stylesheet, which reads the theme's `--zen-*` variables.
public struct PageTable: Sendable {
    public let renderer: String
    public let stylesheet: String

    /// `renderer` reads `zenTableSetup`.
    public init(renderer: String, stylesheet: String) {
        self.renderer = renderer
        self.stylesheet = stylesheet
    }

    static func names(_ url: URL) -> Bool { pageNamesTable(path: url.path(percentEncoded: false)) }

    static let world = WKContentWorld.world(name: "table")

    var userScript: WKUserScript {
        let files = PageRendererFiles(parser: nil, highlighter: nil, renderer: renderer, stylesheet: stylesheet)
        return WKUserScript(
            source: pageRendererScript(renderer: .table, files: files), injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: Self.world)
    }
}
