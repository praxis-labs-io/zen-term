import AppKit

// Finds the favicon of the site a page shows, asking a page on another machine's tunnel for its loopback icons.
@MainActor
final class PageFaviconFinder {
    private let favicons: PageFavicons?
    private(set) var icon: NSImage?
    private(set) var lookup: Task<Void, Never>?
    weak var page: PageSurface?

    init(_ favicons: PageFavicons?) {
        self.favicons = favicons
    }

    func cached(for site: String?) -> NSImage? { site.flatMap { favicons?.cached(for: $0) } }

    func forgetMiss(for site: String?) {
        guard let favicons, let site else { return }
        favicons.forgetMiss(for: site)
    }

    /// Shows `icon`, answering whether it differs from the one shown.
    func show(_ icon: NSImage?) -> Bool {
        guard icon !== self.icon else { return false }
        self.icon = icon
        return true
    }

    func find(shownAt local: URL?, links: @escaping @MainActor () async -> [PageIconLink]) {
        lookup?.cancel()
        guard let favicons, let page, let site = page.faviconSite, let local else { return }
        lookup = Task { [weak self, weak page] in
            let icon = await favicons.icon(
                for: site, at: local,
                isCurrent: { [weak page] in page?.faviconSite == site && page?.hasEnded == false },
                resolve: { [weak page] url in
                    guard let page, !page.hasEnded, page.faviconSite == site else { return nil }
                    guard let tunnel = page.tunnel, PageAddress.isLoopback(url), !tunnel.carries(url) else {
                        return url
                    }
                    guard let forwarded = try? await tunnel.open(url), tunnel.carries(forwarded) else { return nil }
                    return forwarded
                }
            ) { await links() }
            guard let self, let page, !Task.isCancelled, page.faviconSite == site else { return }
            if self.show(icon) { page.delegate?.pageDidChange(page) }
        }
    }

    func end() { lookup?.cancel() }
}
