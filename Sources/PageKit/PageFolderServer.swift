import Foundation

/// Serves a folder over http, so a page opened from a file loads with a real origin, and tells each page that holds
/// a folder when its files change.
@MainActor
public protocol PageFolderServer: AnyObject {
    /// The URL that serves `folder`, ending in `/`, held for `page` until a `keep` that leaves it out. `machine` names
    /// the other machine whose server serves it on its own 127.0.0.1, or nil for this Mac. Throws `PageFolderRefusal`
    /// for a folder that is missing or on a machine out of reach, and tells `page` when it is served again.
    func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL
    /// Holds only `folders`, all on the machine `page` served them from, for `page`. A folder no page holds stops
    /// being served.
    func keep(_ folders: Set<URL>, for page: ServedPage)
    /// The folder on this Mac whose served URL `url` is under, as a page asked for it, with that served URL. Nil for
    /// a URL no folder served now is under.
    func folder(serving url: URL) -> (folder: URL, base: URL)?
}
