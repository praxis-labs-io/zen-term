import Foundation
import ZenTermCore

nonisolated enum HomeFolder {
    static let path = FileManager.default.homeDirectoryForCurrentUser.path.precomposedStringWithCanonicalMapping

    static func abbreviating(_ path: String, home: String = path) -> String {
        abbreviatingHome(path: path, home: spelled(home, in: path))
    }

    // The core compares scalars, and a path can spell an accent in a folder's name in two.
    static func spelled(_ folder: String, in path: String) -> String {
        path.hasPrefix(folder) ? String(path.prefix(folder.count)) : folder
    }

    static func expanding(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}
