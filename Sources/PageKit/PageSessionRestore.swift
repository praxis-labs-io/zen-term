import WebKit

// Restores a page from a saved launch: WebKit's state of its history, else its address, once the folders that history
// loads files from are served again.
@MainActor
final class PageSessionRestore {
    // The state a restore holds until it applies, so a layout written while its folder is served first still keeps it.
    private(set) var held: Data?
    private var deferred: (state: Data?, url: URL, served: URL?, refused: @MainActor () -> Void)?
    weak var page: PageSurface?

    func hold(_ state: Data?) { held = state }

    func forgetDeferred() { deferred = nil }

    func restore(_ state: Data?, else url: URL, serving saved: [URL: URL], refused: @escaping @MainActor () -> Void) {
        guard let page else { return }
        deferred = nil
        page.servedFolderSet.restore(url, saved: saved, history: state != nil, failed: page.failedToServe) {
            [weak self] served, sameOrigins in
            guard let self, let page = self.page else { return }
            let state = sameOrigins ? state : nil
            if let webView = page.readyWebView {
                self.apply(state, else: url, served: served, refused: refused, in: webView)
            } else {
                self.deferred = (state, url, served, refused)
            }
        }
    }

    /// Applies a restore that waited for the web view or its cover, answering whether there was one.
    func applyDeferred(in webView: WKWebView) -> Bool {
        guard let (state, url, served, refused) = deferred else { return false }
        deferred = nil
        apply(
            state.map { page?.servedHistory.current($0) ?? $0 }, else: url,
            served: served.map { page?.servedFolderSet.moved($0)?.url ?? $0 }, refused: refused, in: webView)
        return true
    }

    private func apply(
        _ state: Data?, else url: URL, served: URL?, refused: @MainActor () -> Void, in webView: WKWebView
    ) {
        guard let page else { return }
        page.awaited = nil
        held = nil
        if let state {
            webView.interactionState = state
            if let current = webView.backForwardList.currentItem {
                let shown = (page.tunnel?.remote(current.url) ?? current.url).absoluteString
                if served == nil || page.servedFolders.values.contains(where: { shown.hasPrefix($0.absoluteString) }) {
                    page.carryScripts(for: current.url)
                    page.pendingURL = current.url
                    return
                }
            } else {
                refused()
            }
        }
        if let served {
            page.loadServedURL(served, in: webView, downloadPolicy: .confirm)
        } else {
            page.start(URLRequest(url: url), in: webView)
        }
    }
}
