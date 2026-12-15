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
        downloadPolicy: PageDownloadPolicy = .confirm, preservingScroll offset: CGPoint? = nil
    ) {
        guard let url = request.url, let page else { return }
        page.awaited = nil
        page.made?.stopLoading()
        opening = Task { [weak self, weak page] in
            do {
                let local = PageAddress.webKitForm(of: try await tunnel.open(url))
                guard let self, let page, !Task.isCancelled else { return }
                self.opening = nil
                if reloading, local == page.webView.url {
                    page.awaited = page.webView.reload()
                } else {
                    var forwarded = request
                    forwarded.url = local
                    page.loadRequest(forwarded, in: page.webView, downloadPolicy: downloadPolicy)
                }
                if let navigation = page.awaited, let offset {
                    page.folderReload.keep(offset, for: navigation, at: local)
                }
            } catch {
                guard !Task.isCancelled, let self, let page else { return }
                self.opening = nil
                page.failed(error, at: url)
            }
        }
    }
}
