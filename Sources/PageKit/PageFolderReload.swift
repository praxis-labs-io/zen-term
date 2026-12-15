import WebKit

// Reloads a page whose served file changed, keeping its scroll offset, set again once the reloaded document commits.
@MainActor
final class PageFolderReload {
    private var pending: (navigation: WKNavigation, url: URL, offset: CGPoint)?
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
                if (document.querySelector('.diagram[aria-busy]')) {
                    document.addEventListener('zenDiagramsDrawn', globalThis.zenFinishReloadScroll, {
                        once: true, signal: listeners.signal,
                    });
                    return;
                }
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

    func folderChanged(_ folder: URL) {
        guard let page, !page.hasEnded, !page.servedFolderSet.isServing, !page.coversCommittedPage,
            let made = page.readyWebView,
            let base = page.servedFolders[folder], let shown = made.url,
            (page.tunnel?.remote(shown) ?? shown).absoluteString.hasPrefix(base.absoluteString)
        else { return }
        if let pending, pending.url == shown { return page.reload(preservingScroll: pending.offset) }
        let wasLoading = page.isNavigating || made.isLoading
        let previous = page.awaited
        Task { [weak self, weak page, weak made] in
            guard let page, let made else { return }
            let offset: CGPoint?
            do { offset = try await page.reads.scrollOffset() } catch PageScriptError.replaced { return } catch {
                offset = nil
            }
            guard let self, !page.hasEnded, !page.servedFolderSet.isServing, page.readyWebView != nil,
                !page.tunnelLoads.isOpening, let current = made.url
            else { return }
            if current != shown {
                let document = { (url: URL) in url.absoluteString.prefix { $0 != "#" } }
                if document(current) == document(shown) { self.folderChanged(folder) }
                return
            }
            guard page.awaited === previous, wasLoading || (!page.isNavigating && !made.isLoading) else { return }
            page.reload(preservingScroll: offset)
        }
    }

    func keep(_ offset: CGPoint, for navigation: WKNavigation, at url: URL) {
        pending = (navigation, url, offset)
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
        guard let scroll = pending, scroll.navigation === navigation, webView.url == scroll.url else {
            return forget()
        }
        check = scroll.navigation
        webView.callAsyncJavaScript(
            Self.restores, arguments: ["left": scroll.offset.x, "top": scroll.offset.y], in: nil, in: .defaultClient
        ) { [weak self] _ in
            if self?.pending?.navigation === scroll.navigation { self?.pending = nil }
        }
    }

    func finished(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let check, check === navigation else { return }
        self.check = nil
        webView.evaluateJavaScript("globalThis.zenFinishReloadScroll?.()", in: nil, in: .defaultClient) { _ in }
    }
}
