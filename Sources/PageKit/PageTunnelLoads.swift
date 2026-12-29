import WebKit

// Loads a page on another machine through its tunnel, which forwards the machine's loopback address to one here.
@MainActor
final class PageTunnelLoads {
    private var opening: Task<Void, Never>?
    weak var page: PageSurface?

    var isOpening: Bool { opening != nil }

    func cancel() {
        opening?.cancel()
        opening = nil
    }

    func open(
        _ request: URLRequest, through tunnel: PageTunnel, reloading: Bool,
        downloadPolicy: PageDownloadPolicy = .confirm, afterReload earlier: PageReloadScroll.Pending? = nil
    ) {
        guard let url = request.url else { return }
        open([url], through: tunnel) { [weak page] locals in
            guard let page, let local = locals.first else { return }
            if reloading, local == page.webView.url {
                page.awaited = page.webView.reload()
            } else {
                var forwarded = request
                forwarded.url = local
                page.loadRequest(forwarded, in: page.webView, downloadPolicy: downloadPolicy)
            }
            if reloading, let navigation = page.awaited {
                page.reloadScroll.expect(navigation, at: local, after: earlier)
            }
        }
    }

    /// Forwards `urls`, then answers with this Mac's URL for each. A refusal fails the page at the first.
    func open(_ urls: [URL], through tunnel: PageTunnel, then loads: @escaping @MainActor ([URL]) -> Void) {
        guard let page else { return }
        page.awaited = nil
        page.made?.stopLoading()
        opening = Task { [weak self, weak page] in
            do {
                var locals: [URL] = []
                for url in urls { locals.append(PageAddress.webKitForm(of: try await tunnel.open(url))) }
                guard let self, !Task.isCancelled else { return }
                self.opening = nil
                loads(locals)
            } catch {
                guard !Task.isCancelled, let self, let page else { return }
                self.opening = nil
                page.failed(error, at: urls.first)
            }
        }
    }
}
