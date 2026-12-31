import WebKit
import ZenTermCore

// Answers the Markdown renderer. It loads Mermaid into a document that holds a diagram, and records a diagram Mermaid
// could not draw. Runs in the renderer's world, so a page cannot post for it.
@MainActor
final class PageMarkdownRelay: NSObject, WKScriptMessageHandlerWithReply {
    enum Request: Equatable {
        case mermaid
        case failure(text: String, source: String?)

        init?(_ body: Any) {
            guard let body = body as? [String: Any] else { return nil }
            if let text = body["error"] as? String {
                self = .failure(text: text, source: body["source"] as? String)
            } else if body["load"] as? String == "mermaid" {
                self = .mermaid
            } else {
                return nil
            }
        }
    }

    static let name = "zenMarkdown"

    private let mermaid: @Sendable () async -> String?
    weak var page: PageSurface?

    init(mermaid: @escaping @Sendable () async -> String?) {
        self.mermaid = mermaid
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let request = Request(message.body) else {
            return (nil, "Unknown request")
        }
        switch request {
        case .failure(let text, let source):
            if let page {
                page.console = pageConsoleAppending(console: page.console, kind: .error, text: text, source: source)
            }
            return (nil, nil)
        case .mermaid:
            return await load(into: message.frameInfo, of: message.webView)
        }
    }

    // Run by the app, so a page whose Content-Security-Policy refuses `eval` still gets it. WebKit cannot return the
    // library the source ends in, so the script ends in null.
    private func load(into frame: WKFrameInfo, of webView: WKWebView?) async -> (Any?, String?) {
        guard let source = await mermaid(), let webView else { return (nil, "Mermaid is missing from the app") }
        do {
            _ = try await webView.evaluateJavaScript(source + "\n;null", in: frame, contentWorld: PageMarkdown.world)
            return (nil, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}
