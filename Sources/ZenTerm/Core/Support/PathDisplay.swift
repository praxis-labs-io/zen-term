import Foundation

nonisolated enum PathDisplay {
    static let homePath = FileManager.default.homeDirectoryForCurrentUser.path
    static let homeName = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent

    // A tab or workspace never reads as a bare `~`, nor as `/`.
    static func folderName(_ url: URL) -> String? {
        if url.standardizedFileURL.path == homePath { return homeName }
        let name = url.lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    // A shell titles its pane `~` in the home folder of the machine it runs on.
    static func folderName(fromTitle title: String, home: String = homePath) -> String {
        title == "~" ? (home as NSString).lastPathComponent : title
    }

    static func abbreviatingHome(_ path: String, home: String = homePath) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func expandingHome(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
