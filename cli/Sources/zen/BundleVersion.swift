import AgentSetup
import Foundation

// Installed as a symlink into the app, so the bundle is found from the resolved path.
enum BundleVersion {
    static let unbundled = "0.0.0+src"

    static var current: String { of(executable: Bundle.main.executableURL) }

    static func of(executable: URL?) -> String {
        guard let folder = executable?.resolvingSymlinksInPath().deletingLastPathComponent() else { return unbundled }
        let contents = folder.deletingLastPathComponent()
        if contents.lastPathComponent == "Contents", let version = version(in: contents) { return version }
        // A Linux machine has no app around `zen`, only the agent setup bundle beside it.
        return version(in: folder.appendingPathComponent("\(BundledAgentFiles.bundleName).bundle")) ?? unbundled
    }

    private static func version(in directory: URL) -> String? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }
}
