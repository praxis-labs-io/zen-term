import WebKit

// Brings a page's history to the addresses that serve its folders now, after a server restart changed them, by
// restoring an edited copy of the history WebKit saves.
@MainActor
final class PageServedHistory {
    private struct Saved {
        let state: Data
        let items: [WKBackForwardListItem]
        let shown: URL
    }

    // The edited history of the file a page shows, for once that file's new address commits.
    private var waiting: Saved?
    private weak var replacedLoad: WKNavigation?
    weak var page: PageSurface?

    /// Loads `shown`, the file the page shows, where it is served now, then restores its history. WebKit ends the web
    /// process when a restored state gives the document shown another origin, so the new address commits first.
    func loadShown(_ shown: URL) {
        move(to: shown) { page, saved, served in
            page.servedHistory.waiting = saved
            page.loadServedURL(served, in: page.webView, downloadPolicy: .confirm)
        }
    }

    /// Goes where a history move reaches `url` if its folder is served elsewhere now. False when it is not. WebKit's list
    /// already has the entry it moves to as its current one, or a later move's, which asks for itself.
    func redirect(_ url: URL, in webView: WKWebView) -> Bool {
        guard let page, page.servedFolderSet.moved(remote(url)) != nil else { return false }
        guard webView.backForwardList.currentItem?.url == url else { return true }
        waiting = nil
        move(to: remote(url)) { page, saved, served in
            if let saved {
                page.servedHistory.restore(saved, in: page.webView)
            } else {
                page.loadServedURL(served, in: page.webView, downloadPolicy: .confirm)
            }
        }
        return true
    }

    /// Restores the history that waited for `navigation`, or drops it when the page went elsewhere.
    func committed(_ navigation: WKNavigation?, in webView: WKWebView) {
        guard let saved = waiting else { return }
        waiting = nil
        guard let url = webView.url, remote(url) == saved.shown else { return }
        replacedLoad = navigation
        page?.awaited = nil
        page?.isNavigating = true
        restore(saved, in: webView)
    }

    /// Whether a restored history took the place of `navigation`, so its finish is not the page's.
    func replaced(_ navigation: WKNavigation?) -> Bool { navigation != nil && navigation === replacedLoad }

    /// `state` with the addresses its folders are served at now, or as it is when none changed.
    func current(_ state: Data) -> Data {
        guard let page else { return state }
        let addresses = page.servedFolderSet.movedBases
        guard !addresses.isEmpty else { return state }
        return PageSavedHistory.moved(state, addresses: addresses, keepingLoad: true) ?? state
    }

    // Reads the history before a forward opens, since the move that reached its entry ends by then and WebKit's list
    // goes back to the one before. `loads` takes no history when WebKit's state could not be edited.
    private func move(to shown: URL, then loads: @escaping @MainActor (PageSurface, Saved?, URL) -> Void) {
        guard let page else { return }
        let served = page.servedFolderSet.moved(shown)?.url ?? shown
        page.sessionRestore.hold(nil)
        page.clearFailure()
        page.pendingURL = served
        page.isNavigating = true
        page.awaited = nil
        page.tunnelLoads.cancel()
        let state = page.webView.interactionState as? Data
        let items = Self.items(of: page.webView.backForwardList)
        let bases = movedBases(in: items)
        let edited = { (addresses: [String: String]) in
            state.flatMap { PageSavedHistory.moved($0, addresses: addresses, keepingLoad: false) }
                .map { Saved(state: $0, items: items, shown: served) }
        }
        guard let tunnel = page.tunnel else {
            return loads(page, edited(bases.mapValues(\.absoluteString)), served)
        }
        let olds = Array(bases.keys)
        page.tunnelLoads.open([served] + olds.compactMap { bases[$0] }, through: tunnel) { [weak page] locals in
            guard let page else { return }
            let addresses = zip(olds, locals.dropFirst().map(\.absoluteString))
            loads(page, edited(Dictionary(uniqueKeysWithValues: addresses)), served)
        }
    }

    private func restore(_ saved: Saved, in webView: WKWebView) {
        guard let page else { return }
        webView.interactionState = saved.state
        page.records.carry(from: saved.items, to: Self.items(of: webView.backForwardList))
        guard let current = webView.backForwardList.currentItem, remote(current.url) == saved.shown else {
            return page.loadServedURL(saved.shown, in: webView, downloadPolicy: .confirm)
        }
        page.downloadSaver.requested(current.url, policy: .confirm)
    }

    private func remote(_ url: URL) -> URL { page?.tunnel?.remote(url) ?? url }

    // Keyed by the base as the web view's own URLs spell it, which for another machine's page is a forward's.
    private func movedBases(in items: [WKBackForwardListItem]) -> [String: URL] {
        var bases: [String: URL] = [:]
        for item in items {
            let url = remote(item.url)
            guard let moved = page?.servedFolderSet.moved(url) else { continue }
            let path = url.absoluteString.count - moved.former.absoluteString.count
            bases[String(item.url.absoluteString.dropLast(path))] = moved.base
        }
        return bases
    }

    private static func items(of list: WKBackForwardList) -> [WKBackForwardListItem] {
        list.backList + [list.currentItem].compactMap { $0 } + list.forwardList
    }
}
