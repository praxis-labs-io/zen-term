import WebKit

// The scripts each document of a page runs. The Markdown renderer is over 100 KB of source WebKit takes on every
// load, so only a load of a Markdown file carries it. Only a served page or a rendered Markdown file takes the theme,
// so a dev server's or a site's page never sees a `--zen-*` variable.
@MainActor
final class PageUserScripts {
    private struct Carried: Equatable {
        var markdown = false
        var served = false
        var theme: Bool { markdown || served }
    }

    private let markdown: PageMarkdown?
    private let baseStylesheet: String?
    private(set) var theme: [String: String] = [:]
    private var carried = Carried()

    init(markdown: PageMarkdown?, baseStylesheet: String?) {
        self.markdown = markdown
        self.baseStylesheet = baseStylesheet
    }

    func install(in scripts: WKUserContentController) {
        scripts.addUserScript(PageConsoleRelay.forwardsConsole)
        scripts.addUserScript(PagePaintRelay.reportsPaint)
        if carried.theme {
            let condition = carried.served ? "true" : PageMarkdown.rendersDocument
            scripts.addUserScript(PageThemeScript.userScript(theme: theme, base: baseStylesheet, when: condition))
        }
        if carried.markdown, let markdown { scripts.addUserScript(markdown.userScript) }
    }

    func carry(for url: URL?, served: Bool, in webView: WKWebView?) {
        let markdown = markdown != nil && url.map(PageMarkdown.names) == true
        let next = Carried(markdown: markdown, served: served)
        guard next != carried, let webView else { return }
        carried = next
        reinstall(in: webView)
    }

    // WebKit reads a user script's source only when it adds it, so a new theme replaces the scripts for later loads.
    func restyle(_ theme: [String: String], in webView: WKWebView?) {
        guard theme != self.theme else { return }
        self.theme = theme
        guard let webView else { return }
        if carried.theme { reinstall(in: webView) }
        reapply(in: webView)
    }

    // A document Back or Forward brings from WebKit's page cache runs no user script, so it takes the theme here.
    func reapply(in webView: WKWebView) {
        guard carried.theme else { return }
        webView.callAsyncJavaScript(
            PageThemeScript.applies, arguments: ["values": theme], in: nil, in: PageThemeScript.world)
    }

    private func reinstall(in webView: WKWebView) {
        let scripts = webView.configuration.userContentController
        scripts.removeAllUserScripts()
        install(in: scripts)
    }
}
