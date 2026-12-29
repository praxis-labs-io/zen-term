import WebKit

// Keeps where a page and the panels in it are scrolled across a reload, whoever asked for it.
@MainActor
final class PageReloadScroll {
    struct Pending {
        let url: URL
        let navigation: WKNavigation
        var positions: String?
    }

    private(set) var pending: Pending?
    private var restoring: WKNavigation?

    func expect(_ navigation: WKNavigation, at url: URL, after earlier: Pending?) {
        let read = earlier.flatMap { $0.url == url ? $0.positions : nil }
        pending = Pending(url: url, navigation: navigation, positions: read)
    }

    func forget() {
        pending = nil
        restoring = nil
    }

    func failed(_ navigation: WKNavigation?) {
        if pending?.navigation === navigation { pending = nil }
        if restoring === navigation { restoring = nil }
    }

    // The page being left still shows here, and WebKit runs this script before it commits the reload.
    func responded(in webView: WKWebView) {
        guard let reload = pending, reload.positions == nil else { return }
        webView.callAsyncJavaScript(PageScrollScripts.reads, arguments: [:], in: nil, in: .defaultClient) {
            [weak self] answer in
            guard let self, self.pending?.url == reload.url, self.pending?.positions == nil else { return }
            self.pending?.positions = (try? answer.get()) as? String
        }
    }

    func committed(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let reload = pending, reload.navigation === navigation, webView.url == reload.url,
            let positions = reload.positions
        else { return forget() }
        pending = nil
        restoring = navigation
        webView.callAsyncJavaScript(
            PageScrollScripts.restores, arguments: ["saved": positions], in: nil, in: .defaultClient)
    }

    func finished(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let restoring, restoring === navigation else { return }
        self.restoring = nil
        webView.callAsyncJavaScript(
            PageMarkdown.awaitsDiagrams, arguments: [:], in: nil, in: PageMarkdown.world
        ) { [weak webView] drawn in
            guard case .success = drawn else { return }
            webView?.evaluateJavaScript(PageScrollScripts.settles, in: nil, in: .defaultClient) { _ in }
        }
    }
}
