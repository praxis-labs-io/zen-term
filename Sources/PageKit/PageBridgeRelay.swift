import ControlProtocol
import Foundation
import WebKit

// Validates and parses messages posted from a page through `window.zen.send(value)`.
enum PageBridgeMessage {
    struct Parsed: Equatable {
        let json: String
        let value: JSONValue
    }

    enum ValidationError: Error, Equatable {
        case invalidType
        case invalidJSON
        case tooLarge
        case carriesTag

        var message: String {
            switch self {
            case .invalidType: "Message must be a JSON string."
            case .invalidJSON: "Value cannot be serialized as JSON."
            case .tooLarge: "Message exceeds 16 KiB."
            case .carriesTag: "Message cannot contain a <zen or </zen tag."
            }
        }
    }

    static func isAllowed(
        isMainFrame: Bool, originProtocol: String, originHost: String, requestURL: URL?,
        isServed: (URL) -> Bool
    ) -> Bool {
        guard isMainFrame else { return false }
        let scheme = originProtocol.lowercased()
        if (scheme == "http" || scheme == "https") && PageAddress.isLoopback(originHost) { return true }
        if let requestURL, isServed(requestURL) { return true }
        return false
    }

    static func parse(_ body: Any) -> Result<Parsed, ValidationError> {
        guard let json = body as? String else { return .failure(.invalidType) }
        guard json.utf8.count <= ControlWire.maxPageMessageBytes else { return .failure(.tooLarge) }
        guard !ZenEnvelope.carriesTag(json) else { return .failure(.carriesTag) }
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) else {
            return .failure(.invalidJSON)
        }
        guard !containsTag(value) else { return .failure(.carriesTag) }
        return .success(Parsed(json: json, value: value))
    }

    private static func containsTag(_ value: JSONValue) -> Bool {
        switch value {
        case .null, .bool, .number:
            return false
        case .string(let text):
            return ZenEnvelope.carriesTag(text)
        case .array(let items):
            return items.contains(where: containsTag)
        case .object(let fields):
            return fields.contains { ZenEnvelope.carriesTag($0.key) || containsTag($0.value) }
        }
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
                window.zen = Object.freeze({
                    async send(value) {
                        let json;
                        try {
                            json = JSON.stringify(value);
                        } catch (error) {
                            throw new TypeError(error && error.message ? error.message : 'Value cannot be serialized as JSON.');
                        }
                        if (json === undefined) {
                            throw new TypeError('Value cannot be serialized as JSON.');
                        }
                        if (new TextEncoder().encode(json).length > \(ControlWire.maxPageMessageBytes)) {
                            throw new RangeError('Message exceeds 16 KiB.');
                        }
                        if (/<\\/?zen/i.test(json)) {
                            throw new Error('Message cannot contain a <zen or </zen tag.');
                        }
                        return await handler.postMessage(json);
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
        case .failure(let error):
            return (nil, error.message)
        case .success(let parsed):
            let error = await page.receiveBridgeMessage(json: parsed.json, value: parsed.value)
            return (nil, error)
        }
    }
}
