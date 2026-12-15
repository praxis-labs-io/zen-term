import WebKit

// The scripts each document of a page runs. The Markdown renderer is over 100 KB of source WebKit takes on every
// load, so only a load of a Markdown file carries it.
@MainActor
final class PageUserScripts {
    private let markdown: PageMarkdown?
    private(set) var theme: [String: String] = [:]
    private var carriesMarkdown = false

    init(markdown: PageMarkdown?) {
        self.markdown = markdown
    }

    func install(in scripts: WKUserContentController) {
        scripts.addUserScript(PageConsoleRelay.forwardsConsole)
        scripts.addUserScript(PagePaintRelay.reportsPaint)
        if carriesMarkdown, let markdown { scripts.addUserScript(markdown.userScript(theme: theme)) }
    }

    func carry(for url: URL?, in webView: WKWebView?) {
        let carries = markdown != nil && url.map(PageMarkdown.names) == true
        guard carries != carriesMarkdown, let webView else { return }
        carriesMarkdown = carries
        reinstall(in: webView)
    }

    // WebKit reads a user script's source only when it adds it, so a new theme replaces the scripts for later loads.
    func restyle(_ theme: [String: String], in webView: WKWebView?) {
        guard theme != self.theme else { return }
        self.theme = theme
        guard markdown != nil, let webView else { return }
        reinstall(in: webView)
        webView.callAsyncJavaScript(
            PageMarkdown.appliesTheme, arguments: ["values": theme], in: nil, in: PageMarkdown.world)
    }

    private func reinstall(in webView: WKWebView) {
        let scripts = webView.configuration.userContentController
        scripts.removeAllUserScripts()
        install(in: scripts)
    }
}
