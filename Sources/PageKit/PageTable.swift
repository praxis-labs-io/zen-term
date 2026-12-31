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

    static let marker = "zenTableSetup"

    // Past this many cells the table is cut: WebKit takes about half a second to lay them out.
    static let maxCells = 100_000

    static let showsTable = """
        /\\.(csv|tsv)$/i.test(location.pathname)
            && ['text/csv', 'text/tab-separated-values', 'text/plain'].includes(document.contentType)
        """

    var userScript: WKUserScript {
        let setup: [String: Any] = ["stylesheet": stylesheet, "maxCells": Self.maxCells]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = """
            if (\(Self.showsTable)) {
            globalThis.\(Self.marker) = \(json ?? "null");
            \(renderer)
            }
            """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world)
    }
}
