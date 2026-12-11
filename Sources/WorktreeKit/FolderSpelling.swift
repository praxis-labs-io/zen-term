import Foundation

// How a typed folder is spelled among the folders the app knows, so a symlink twin addresses the same workspace.
public nonisolated enum FolderSpelling {
    // The first tier holding the folder decides, and an exact spelling in it wins over a symlink twin.
    public static func spelling(of path: String, among tiers: [[URL]]) -> String {
        let typed = URL(fileURLWithPath: path).standardizedFileURL.path
        let wanted = resolvedFolder(URL(fileURLWithPath: path))
        for tier in tiers {
            if tier.contains(where: { $0.standardizedFileURL.path == typed }) { return path }
            let matches = Set(tier.filter { resolvedFolder($0) == wanted }.map(\.standardizedFileURL.path))
            if matches.count == 1, let spelled = matches.first { return spelled }
            if !matches.isEmpty { return path }
        }
        return path
    }

    public static func resolvedFolder(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func spellsExactly(_ path: String, oneOf known: [URL]) -> Bool {
        let typed = URL(fileURLWithPath: path).standardizedFileURL.path
        return known.contains { $0.standardizedFileURL.path == typed }
    }
}
