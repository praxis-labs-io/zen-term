import ControlProtocol
import Foundation
import WebKit
import ZenTermCore

// Validates and parses messages posted from a page through `window.zen.send(value)`.
enum PageBridgeMessage {
    struct Parsed: Equatable {
        let json: String
        let value: JSONValue
    }

    static func isAllowed(
        isMainFrame: Bool, originProtocol: String, originHost: String, requestURL: URL?,
        isServed: (URL) -> Bool
    ) -> Bool {
        guard isMainFrame else { return false }
        if isLoopbackPage(scheme: originProtocol, host: originHost) { return true }
        if let requestURL, isServed(requestURL) { return true }
        return false
    }

    enum Outcome: Equatable {
        case message(Parsed)
        case refused(PageMessageRefusal)
    }

    static func parse(_ body: Any) -> Outcome {
        guard let json = body as? String else { return .refused(.invalidType) }
        if let refusal = pageMessageRefusal(json: json) { return .refused(refusal) }
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) else {
            return .refused(.invalidJson)
        }
        return .message(Parsed(json: json, value: value))
    }
}

// Exposes `window.zen.send(value)` on main frames under served folders or loopback hosts and forwards messages to the page.
@MainActor
final class PageBridgeRelay: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "zenBridge"

    static let installsBridge = WKUserScript(
        source: """
            (() => {
                const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(name);
                if (!handler) return;
                const encodes = (\(pageScriptSource(file: .bridge)))(\(ControlWire.maxPageMessageBytes));
                window.zen = Object.freeze({
                    async send(value) {
                        return await handler.postMessage(encodes(value));
                    },
                });
            })();
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)

    weak var page: PageSurface?

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let page, !page.hasEnded else { return (nil, "The page is closed.") }
        let origin = message.frameInfo.securityOrigin
        guard
            PageBridgeMessage.isAllowed(
                isMainFrame: message.frameInfo.isMainFrame, originProtocol: origin.protocol, originHost: origin.host,
                requestURL: message.frameInfo.request.url, isServed: { page.isServedURL($0) })
        else {
            return (nil, "Only a served or loopback main frame can send messages.")
        }
        switch PageBridgeMessage.parse(message.body) {
        case .refused(let refusal):
            return (nil, pageMessageRefusalMessage(refusal: refusal))
        case .message(let parsed):
            let error = await page.receiveBridgeMessage(json: parsed.json, value: parsed.value)
            return (nil, error)
        }
    }
}
