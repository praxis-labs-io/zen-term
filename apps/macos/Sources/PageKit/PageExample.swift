import WebKit

// The scheme handler owns one response. There is no file grant, live data store, bridge or download delegate.
@MainActor
final class PageExample: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    var onReady: (() -> Void)?
    private let data: Data
    private let markdown: PageMarkdown?
    private let scheme = "zen-example"
    private var pending = true
    let url: URL

    init(_ data: Data, markdown: PageMarkdown?) {
        self.data = data
        self.markdown = markdown
        let suffix = markdown == nil ? "html" : "md"
        guard let address = URL(string: "\(scheme)://bundle/page.\(suffix)") else {
            preconditionFailure("Invalid example address")
        }
        url = address
    }

    func makeView(theme: [String: String]) -> PageWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(self, forURLScheme: scheme)
        let scripts = config.userContentController
        scripts.addUserScript(PageThemeScript.userScript(theme: theme, base: nil))
        if let markdown { scripts.addUserScript(markdown.userScript) }
        scripts.addUserScript(
            WKUserScript(
                source: """
                    const sheet = new CSSStyleSheet();
                    sheet.replaceSync(`:root {
                        scrollbar-width: thin;
                        scrollbar-color: var(--zen-ink-faint) var(--zen-background);
                    }`);
                    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
                    for (const event of ['contextmenu', 'dragstart', 'dragover', 'drop']) {
                        document.addEventListener(event, e => e.preventDefault(), true);
                    }
                    addEventListener('load', () => {
                        for (const link of [...document.links]) link.removeAttribute('href');
                    });
                    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        scripts.addUserScript(
            WKUserScript(
                source: Self.keyboard, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = PageWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        return view
    }

    private static let keyboard = """
        const clearMark = () => document.querySelector('[data-example-focus]')?.removeAttribute('data-example-focus');
        document.addEventListener('pointerdown', clearMark);
        document.addEventListener('focusin', ({target}) => {
            if (!target.hasAttribute('data-example-focus')) clearMark();
        });
        window.exampleKey = action => {
            const controls = [...document.querySelectorAll('button, summary, [role="button"], input[type="search"]')].filter(el => !el.closest('[inert]') && el.checkVisibility());
            const current = document.querySelector('[data-example-focus]') || document.activeElement;
            if (action === 'blur') return clearMark();
            if (action === 'activate') return current?.click();
            const delta = action === 'previous' ? -1 : 1;
            if (!controls.length) {
                if (action !== 'focus') scrollBy(0, delta * innerHeight / 2);
                return;
            }
            const index = controls.indexOf(current);
            const next = action === 'focus' || index < 0 ? 0 : (index + delta + controls.length) % controls.length;
            clearMark();
            controls[next].setAttribute('data-example-focus', '');
            controls[next].focus({focusVisible: true});
            controls[next].scrollIntoView({block: 'nearest'});
        };
        document.addEventListener('keydown', event => {
            if (event.target instanceof HTMLInputElement &&
                !['ArrowDown', 'ArrowUp'].includes(event.key)) return;
            const actions = {ArrowDown: 'next', ArrowRight: 'next', ArrowUp: 'previous', ArrowLeft: 'previous'};
            if (actions[event.key]) {
                event.preventDefault();
                window.exampleKey(actions[event.key]);
            }
        });
        """

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard markdown != nil else { return ready() }
        webView.callAsyncJavaScript(PageMarkdown.awaitsDiagrams, arguments: [:], in: nil, in: PageMarkdown.world) {
            [weak self] _ in self?.ready()
        }
    }

    private func ready() {
        onReady?()
        onReady = nil
    }

    func admit(_ request: URL?, mainFrame: Bool, download: Bool) -> Bool {
        guard pending, mainFrame, !download, request == url else { return false }
        pending = false
        return true
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        admit(
            action.request.url, mainFrame: action.targetFrame?.isMainFrame == true,
            download: action.shouldPerformDownload)
            ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let type = markdown == nil ? "text/html" : "text/plain"
        let policy =
            "default-src 'none'; font-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
            + "base-uri 'none'; form-action 'none'"
        guard task.request.url == url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": type + "; charset=utf-8", "Content-Security-Policy": policy])
        else { return task.didFailWithError(URLError(.unsupportedURL)) }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
