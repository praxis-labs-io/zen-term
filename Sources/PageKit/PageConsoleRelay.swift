import WebKit

// Holds its page weakly: the content controller retains its handlers, and the page holds the controller's web view.
@MainActor
final class PageConsoleRelay: NSObject, WKScriptMessageHandler {
    static let name = "zenConsole"
    private static let longestText = 2000

    static let forwardsConsole = WKUserScript(
        source: """
            (() => {
                const handler = window.webkit.messageHandlers.\(name);
                const post = (kind, text, source) => {
                    try { handler.postMessage({ kind, text: String(text), source: source || '' }); } catch {}
                };
                const describe = (values) => values.map((value) => {
                    if (value instanceof Error) return String(value);
                    if (typeof value === 'object' && value !== null) {
                        try { return JSON.stringify(value); } catch { return String(value); }
                    }
                    return String(value);
                }).join(' ');
                for (const [name, kind] of [['warn', 'warning'], ['error', 'error']]) {
                    const original = console[name];
                    console[name] = function (...values) {
                        try { post(kind, describe(values)); } catch {}
                        return original.apply(this, values);
                    };
                }
                addEventListener('error', (event) => {
                    const target = event.target;
                    if (target instanceof Element) {
                        const url = target.currentSrc || target.src || target.href || '';
                        post('load', `${target.tagName.toLowerCase()} did not load`, url);
                        return;
                    }
                    const at = event.filename ? `${event.filename}:${event.lineno}` : '';
                    post('exception', event.message || describe([event.error]), at);
                }, true);
                addEventListener('unhandledrejection', (event) => {
                    post('exception', `Unhandled rejection: ${describe([event.reason])}`, '');
                });
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)

    weak var page: PageSurface?

    // The page can post to the handler itself, so a body of any other shape is dropped.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
            let kind = (body["kind"] as? String).flatMap(PageConsole.Kind.init(rawValue:)),
            let text = body["text"] as? String
        else { return }
        let source = (body["source"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(Self.longestText)) }
        page?.console.append(kind, String(text.prefix(Self.longestText)), source: source)
    }
}
