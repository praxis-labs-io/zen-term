import WebKit

// WebKit takes the click, so the pane around it never sees one: taking first responder is the pane's cue.
final class PageWebView: WKWebView {
    var onFocus: (() -> Void)?
    var onResign: (() -> Void)?

    static func configuration(for machine: String?, agentID: String?) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if let id = PageStore.identifier(machine: machine, agentID: agentID) {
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

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }
}
