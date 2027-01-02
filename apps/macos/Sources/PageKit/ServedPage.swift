import Foundation

/// A page that loads files from a folder a `PageFolderServer` serves.
@MainActor
public protocol ServedPage: AnyObject {
    /// A file in `folder`, which the page holds, changed.
    func servedFolderChanged(_ folder: URL)
    /// `folder` is now served at `base`, ending in `/`, as when its server restarted.
    func servedFolderMoved(_ folder: URL, to base: URL)
    /// `folder`, which the page holds and which could not be served, is served now.
    func servedFolderReturned(_ folder: URL)
}
