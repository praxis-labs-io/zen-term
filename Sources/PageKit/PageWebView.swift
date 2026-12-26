import WebKit

// WebKit takes the click, so the pane around it never sees one: taking first responder is the pane's cue.
final class PageWebView: WKWebView {
    var onFocus: (() -> Void)?
    var onResign: (() -> Void)?
    var onInteraction: (() -> Void)?
    var onPress: (() -> Void)?
    var onMenu: ((NSMenu) -> Void)?

    // AppKit calls this for WebKit's menu too, and never for a page that cancels `contextmenu`.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        onMenu?(menu)
    }

    override func mouseDown(with event: NSEvent) {
        onPress?()
        onInteraction?()
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 { onInteraction?() }
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        onPress?()
        onInteraction?()
        super.keyDown(with: event)
    }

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
