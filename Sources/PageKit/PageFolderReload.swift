import WebKit

// Tells a page its served file changed, and reloads it unless the page takes the change itself. The reload keeps the
// scroll offset, set again once the reloaded document commits and once its diagrams, which change the page's height,
// are drawn, and the fields the person changed.
@MainActor
final class PageFolderReload {
    private var pending: (navigation: WKNavigation, url: URL, kept: PageReloadKept)?
    private var check: WKNavigation?
    weak var page: PageSurface?

    // WebKit can apply its history offset after the DOM load event and before didFinish.
    private static let restores = """
        await new Promise(resolve => {
            const listeners = new AbortController();
            const finish = () => {
                listeners.abort();
                delete globalThis.zenFinishReloadScroll;
                resolve();
            };
            const restore = () => window.scrollTo({ left, top, behavior: 'instant' });
            const atOffset = () => Math.abs(window.scrollX - left) < 1 && Math.abs(window.scrollY - top) < 1;
            let restoredEarly = false;
            const ready = () => {
                restore();
                restoredEarly = atOffset();
                if (restoredEarly) resolve();
            };
            globalThis.zenFinishReloadScroll = () => {
                if (!atOffset()) restore();
                finish();
            };
            for (const event of ['wheel', 'touchmove', 'pointerdown', 'keydown']) {
                window.addEventListener(event, event => {
                    if (event.isTrusted) finish();
                }, { capture: true, signal: listeners.signal });
            }
            window.addEventListener('load', () => {
                if (restoredEarly && !atOffset()) finish();
            }, { once: true, signal: listeners.signal });
            window.addEventListener('pagehide', finish, { once: true, signal: listeners.signal });
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', ready, { once: true, signal: listeners.signal });
            } else {
                ready();
            }
        });
        """

    // `asking` is false when the page was asked about this change already and moved within its document since.
    func folderChanged(_ folder: URL, asking: Bool = true) {
        guard let page, !page.hasEnded, !page.servedFolderSet.isServing, !page.coversCommittedPage,
            let made = page.readyWebView,
            let base = page.servedFolders[folder], let shown = made.url,
            (page.tunnel?.remote(shown) ?? shown).absoluteString.hasPrefix(base.absoluteString)
        else { return }
        if let pending, pending.url == shown { return page.reload(keeping: pending.kept) }
        let wasLoading = page.isNavigating || made.isLoading
        let previous = page.awaited
        Task { [weak self, weak page, weak made] in
            guard let page, let made else { return }
            let kept: PageReloadKept
            do {
                guard case .reload(let asked) = try await page.reads.changeAnswer(asking: asking) else { return }
                kept = asked
            } catch PageScriptError.replaced { return } catch {
                kept = PageReloadKept()
            }
            guard let self, !page.hasEnded, !page.servedFolderSet.isServing, page.readyWebView != nil,
                !page.tunnelLoads.isOpening, let current = made.url
            else { return }
            if current != shown {
                let document = { (url: URL) in url.absoluteString.prefix { $0 != "#" } }
                if document(current) == document(shown) { self.folderChanged(folder, asking: false) }
                return
            }
            guard page.awaited === previous, wasLoading || (!page.isNavigating && !made.isLoading) else { return }
            page.reload(keeping: kept)
        }
    }

    func keep(_ kept: PageReloadKept, for navigation: WKNavigation, at url: URL) {
        pending = kept.isEmpty ? nil : (navigation, url, kept)
    }

    func forget() {
        pending = nil
        check = nil
    }

    func failed(_ navigation: WKNavigation?) {
        if pending?.navigation === navigation { pending = nil }
        if check === navigation { check = nil }
    }

    func committed(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let reload = pending, reload.navigation === navigation, webView.url == reload.url else {
            return forget()
        }
        if let fields = reload.kept.fields {
            webView.callAsyncJavaScript(
                PageFieldCarry.restores, arguments: ["kept": fields, "wait": PageFieldCarry.lateFieldWait], in: nil,
                in: .defaultClient)
        }
        guard let offset = reload.kept.offset else { return forget() }
        check = reload.navigation
        webView.callAsyncJavaScript(
            Self.restores, arguments: ["left": offset.x, "top": offset.y], in: nil, in: .defaultClient
        ) { [weak self] _ in
            if self?.pending?.navigation === reload.navigation { self?.pending = nil }
        }
    }

    func finished(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let check, check === navigation else { return }
        self.check = nil
        webView.callAsyncJavaScript(
            PageMarkdown.awaitsDiagrams, arguments: [:], in: nil, in: PageMarkdown.world
        ) { [weak webView] drawn in
            guard case .success = drawn else { return }
            webView?.evaluateJavaScript("globalThis.zenFinishReloadScroll?.()", in: nil, in: .defaultClient) { _ in }
        }
    }
}
