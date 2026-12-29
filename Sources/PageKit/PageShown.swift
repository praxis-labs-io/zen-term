import ControlProtocol
import Foundation

/// What a page reports it shows: the page's address, title and response, or, while a failed load covers the
/// page, the failed address and nothing of the page beneath it.
public struct PageShown: Equatable, Sendable {
    public let url: URL?
    /// The page's own title on one line, nil when it has none or only whitespace, so the reader falls back to what the address names.
    public let title: String?
    public let status: Int?
    public let contentType: String?

    public init(url: URL?, title: String?, status: Int?, contentType: String?) {
        self.url = url
        self.title = DisplayName.shown(title)
        self.status = status
        self.contentType = contentType
    }

    /// What the address names, on one line: its host, else its last path component. Empty with no address, for
    /// `about:blank` and when only whitespace is left.
    public var addressName: String {
        guard let url, url.scheme?.lowercased() != "about" else { return "" }
        return DisplayName.shown(url.host() ?? url.lastPathComponent) ?? ""
    }

    /// The page's name: its title, else the name of `file`, the file it was served from, else what its address names.
    public func name(servedFrom file: URL?) -> String {
        title ?? DisplayName.shown(file?.lastPathComponent) ?? addressName
    }

    /// The page as it shows under `failure`: the failed address, else the page's own, with no title or response.
    public func covered(by failure: PageFailure?) -> PageShown {
        guard let failure else { return self }
        return PageShown(url: failure.url ?? url, title: nil, status: nil, contentType: nil)
    }
}
