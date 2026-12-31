import Foundation
import ZenTermCore

nonisolated enum HomeFolder {
    static let path = FileManager.default.homeDirectoryForCurrentUser.path.precomposedStringWithCanonicalMapping

    static func abbreviating(_ path: String, home: String = path) -> String {
        abbreviatingHome(path: path, home: spelled(home, in: path))
    }

    // The core compares scalars, and a path can spell an accent in the home folder's name in two.
    private static func spelled(_ home: String, in path: String) -> String {
        path.hasPrefix(home) ? String(path.prefix(home.count)) : home
    }

    static func expanding(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}
