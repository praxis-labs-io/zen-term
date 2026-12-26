import Foundation
import WorktreeKit

extension Array where Element == Workspace {
    // Entries can share a folder. The title tells them apart, and one that matches none is no guess at another.
    func entry(at folder: URL, titled title: String) -> Workspace? {
        let path = folder.standardizedFileURL.path
        let sharing = filter { $0.path.standardizedFileURL.path == path }
        return sharing.count > 1 ? sharing.first { $0.title == title } : sharing.first
    }
}
