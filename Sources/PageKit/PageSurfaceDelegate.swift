import Foundation

/// What a web pane's page reports to its host.
@MainActor
public protocol PageSurfaceDelegate: AnyObject {
    /// The URL, title, loading state or history changed.
    func pageDidChange(_ page: PageSurface)
    /// The person clicked into the page, so its pane takes focus.
    func pageWantsFocus(_ page: PageSurface)
    /// A download saved its file, or failed.
    func page(_ page: PageSurface, ended download: PageDownloads.Item)
    /// Asks whether the person wants to save the named download from the given site.
    func page(_ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void)
    /// A load finished, so what the page shows is worth keeping.
    func pageDidFinishLoad(_ page: PageSurface)
    /// The page sent a JSON message through `window.zen.send(value)` when no wait held it; returns nil on delivery or
    /// the refusal reason.
    func page(_ page: PageSurface, didSendMessage json: String) async -> String?
}

extension PageSurfaceDelegate {
    public func page(_ page: PageSurface, didSendMessage json: String) async -> String? {
        "This page has no parent pane."
    }
}
