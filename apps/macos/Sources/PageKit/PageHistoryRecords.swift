import ControlProtocol
import WebKit

// What each history entry of a page loaded as, and the id it keeps while it stays in the list. A page restored from
// the back-forward cache commits with no response, so each entry keeps its status.
@MainActor
final class PageHistoryRecords {
    private(set) var status: Int?
    private(set) var contentType: String?
    private var response: (url: URL?, status: Int?, contentType: String?)?
    private let statuses = NSMapTable<WKBackForwardListItem, NSNumber>.weakToStrongObjects()
    private let contentTypes = NSMapTable<WKBackForwardListItem, NSString>.weakToStrongObjects()
    private let ids = NSMapTable<WKBackForwardListItem, NSUUID>.weakToStrongObjects()

    func received(_ answer: URLResponse) {
        response = (answer.url, (answer as? HTTPURLResponse)?.statusCode, answer.mimeType)
    }

    func committed(in webView: WKWebView) {
        let entry = webView.backForwardList.currentItem
        if let response, response.url == webView.url {
            status = response.status
            contentType = response.contentType
            remember(in: webView)
        } else {
            status = entry.flatMap { statuses.object(forKey: $0)?.intValue }
            contentType = entry.flatMap { contentTypes.object(forKey: $0) as String? }
        }
        response = nil
    }

    func remember(in webView: WKWebView) {
        guard let entry = webView.backForwardList.currentItem, entry.url == webView.url else { return }
        statuses.setObject(status.map { NSNumber(value: $0) }, forKey: entry)
        contentTypes.setObject(contentType.map { $0 as NSString }, forKey: entry)
    }

    /// Gives each entry of `new` what the entry at its place in `old` had, when the two are the same history.
    func carry(from old: [WKBackForwardListItem], to new: [WKBackForwardListItem]) {
        guard old.count == new.count else { return }
        for (old, new) in zip(old, new) {
            statuses.setObject(statuses.object(forKey: old), forKey: new)
            contentTypes.setObject(contentTypes.object(forKey: old), forKey: new)
            ids.setObject(ids.object(forKey: old), forKey: new)
        }
    }

    func knownID(of item: WKBackForwardListItem) -> UUID? {
        ids.object(forKey: item) as UUID?
    }

    // A failure covering the current entry shows in its place, so `covered` moves the current and back entries one back.
    func entries(
        of list: WKBackForwardList, covered: Bool, tunnel: PageTunnel?, file: (URL) -> URL?,
        favicons: PageFaviconFinder
    ) -> [PageHistoryEntry] {
        guard let current = list.currentItem else { return [] }
        let items =
            list.forwardList.enumerated().map { ($0.offset + 1, $0.element) }.reversed()
            + [(0, current)]
            + list.backList.reversed().enumerated().map { (-$0.offset - 1, $0.element) }
        return items.map { place, item in
            let offset = covered && place <= 0 ? place - 1 : place
            let url = tunnel?.remote(item.url) ?? item.url
            let id = ids.object(forKey: item) ?? NSUUID()
            ids.setObject(id, forKey: item)
            let file = file(url)
            return PageHistoryEntry(
                id: id as UUID, offset: offset, url: url, title: DisplayName.shown(item.title) ?? "", file: file,
                contentType: contentTypes.object(forKey: item) as String?,
                favicon: favicons.cached(for: PageFavicons.site(of: url, showing: file, on: tunnel?.machine)))
        }
    }
}
