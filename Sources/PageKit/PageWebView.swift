import CryptoKit
import WebKit

// WebKit takes the click, so the pane around it never sees one: taking first responder is the pane's cue.
final class PageWebView: WKWebView {
    var onFocus: (() -> Void)?

    // A page on another machine keeps its sign-ins in a store of that machine's own.
    static func configuration(for machine: String?) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if let machine {
            var bytes = Array(SHA256.hash(data: Data("zen.page-store:\(machine)".utf8)).prefix(16))
            bytes[6] = bytes[6] & 0x0F | 0x80
            bytes[8] = bytes[8] & 0x3F | 0x80
            let id = UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        } else {
            configuration.websiteDataStore = .default()
        }
        configuration.applicationNameForUserAgent = PageUserAgent.current
        return configuration
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}
