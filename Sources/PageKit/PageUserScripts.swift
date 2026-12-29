import WebKit

// The scripts each document of a page runs. The Markdown renderer is over 100 KB of source WebKit takes on every
// load, so only a load of a Markdown file carries it. Only a served page or a rendered Markdown file takes the theme,
// so a dev server's or a site's page never sees a `--zen-*` variable.
@MainActor
final class PageUserScripts {
    struct Carried: Equatable {
        var markdown = false
        var served = false
        var bridge = false
        var code = false
        var table = false

        // The script expression a document must meet to take the theme, nil for a page that never takes it.
        var themeCondition: String? { served ? "true" : markdown ? PageMarkdown.rendersDocument : nil }
    }

    private let markdown: PageMarkdown?
    private let baseStylesheet: String?
    private let fileStylesheet: String?
    private let code: PageCode?
    private let table: PageTable?
    private(set) var theme: [String: String] = [:]
    private(set) var carried = Carried()
    var carriesMarkdown: Bool { carried.markdown }

    init(
        markdown: PageMarkdown?, baseStylesheet: String?, fileStylesheet: String? = nil, code: PageCode? = nil,
        table: PageTable? = nil
    ) {
        self.markdown = markdown
        self.baseStylesheet = baseStylesheet
        self.fileStylesheet = fileStylesheet
        self.code = code
        self.table = table
    }

    func install(in scripts: WKUserContentController) {
        scripts.addUserScript(PageConsoleRelay.forwardsConsole)
        scripts.addUserScript(PagePaintRelay.reportsPaint)
        if carried.bridge { scripts.addUserScript(PageBridgeRelay.installsBridge) }
        if let condition = carried.themeCondition {
            scripts.addUserScript(
                PageThemeScript.userScript(theme: theme, base: baseStylesheet, file: fileStylesheet, when: condition))
        }
        if carried.markdown, let markdown { scripts.addUserScript(markdown.userScript) }
        if carried.code, let code { scripts.addUserScript(code.userScript) }
        if carried.table, let table { scripts.addUserScript(table.userScript) }
    }

    func answerRenderer(of page: PageSurface, in scripts: WKUserContentController) {
        guard let markdown else { return }
        let relay = PageMarkdownRelay(mermaid: markdown.mermaid)
        relay.page = page
        scripts.addScriptMessageHandler(relay, contentWorld: PageMarkdown.world, name: PageMarkdownRelay.name)
    }

    func carry(for url: URL?, served: Bool, loopback: Bool, in webView: WKWebView?) {
        let next = Carried(
            markdown: markdown != nil && url.map(PageMarkdown.names) == true,
            served: served,
            bridge: served || loopback,
            code: code != nil && served && url.map(PageCode.mayShow) == true,
            table: table != nil && served && url.map(PageTable.names) == true)
        guard next != carried else { return }
        carried = next
        guard let webView else { return }
        reinstall(in: webView)
    }

    // WebKit reads a user script's source only when it adds it, so a new theme replaces the scripts for later loads.
    func restyle(_ theme: [String: String], in webView: WKWebView?) {
        guard theme != self.theme else { return }
        self.theme = theme
        guard let webView else { return }
        if carried.themeCondition != nil { reinstall(in: webView) }
        reapply(in: webView)
    }

    // A document Back or Forward brings from WebKit's page cache runs no user script, so it takes the theme here.
    func reapply(in webView: WKWebView) {
        webView.callAsyncJavaScript(
            PageThemeScript.applies, arguments: ["values": theme], in: nil, in: PageThemeScript.world)
        webView.evaluateJavaScript(PageMarkdown.redraws, in: nil, in: PageMarkdown.world)
    }

    private func reinstall(in webView: WKWebView) {
        let scripts = webView.configuration.userContentController
        scripts.removeAllUserScripts()
        install(in: scripts)
    }
}
