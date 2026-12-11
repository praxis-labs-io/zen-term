import Foundation

extension Workspace {
    /// The deepest of `entries` holding `folder` inside its repo, each the same depth; empty when none does. A linked
    /// worktree's folder reaches its repo's entries, and an entry above the repo never claims it. Blocks on git.
    public static func holders(of folder: URL, among entries: [Workspace]) -> [Workspace] {
        let held = FolderSpelling.resolvedFolder(folder)
        let checkouts = WorktreeStore.checkouts(of: folder, on: .thisMac).map(FolderSpelling.resolvedFolder)
        let repo = checkouts.first ?? held
        let anchor =
            checkouts.filter { isPath(held, inside: $0) }.max { $0.count < $1.count }
            .map { repo + held.dropFirst($0.count) } ?? repo
        let holders = entries.map { ($0, FolderSpelling.resolvedFolder($0.path)) }
            .filter { isPath($0.1, inside: repo) && isPath(anchor, inside: $0.1) }
        guard let deepest = holders.map(\.1.count).max() else { return [] }
        return holders.filter { $0.1.count == deepest }.map(\.0)
    }

    private static func isPath(_ path: String, inside folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }
}
