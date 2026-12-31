import WebKit
import ZenTermCore

// Holds its page weakly: the content controller retains its handlers, and the page holds the controller's web view.
@MainActor
final class PageConsoleRelay: NSObject, WKScriptMessageHandler {
    static let name = "zenConsole"

    static let forwardsConsole = WKUserScript(
        source: "(\(pageScriptSource(file: .console)))"
            + "((message) => window.webkit.messageHandlers.\(name).postMessage(message));",
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)

    weak var page: PageSurface?

    // The page can post to the handler itself, so a body of any other shape is dropped.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
            let kind = (body["kind"] as? String).flatMap(pageConsoleKindNamed(name:)),
            let text = body["text"] as? String
        else { return }
        guard let page else { return }
        page.console = pageConsoleAppending(
            console: page.console, kind: kind, text: text, source: body["source"] as? String)
    }
}
