import WebKit

// Holds its page weakly, as `PageConsoleRelay` does. Runs in the client world, so a page cannot post for it.
@MainActor
final class PagePaintRelay: NSObject, WKScriptMessageHandler {
    static let name = "zenPaint"

    // Two frames after the document is parsed, the first holds what the parse laid out.
    static let reportsPaint = WKUserScript(
        source: """
            requestAnimationFrame(() => requestAnimationFrame(() => {
                window.webkit.messageHandlers.\(name).postMessage(null);
            }));
            """,
        injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)

    weak var page: PageSurface?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        page?.uncover()
    }
}
