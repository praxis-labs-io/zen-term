import CryptoKit
import Foundation

// Names a build in its socket paths: a relaunch binds the paths its shells hold, and two builds never share one.
enum SocketFlavor {
    static let current = name(
        bundleURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier,
        executable: Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))

    // A bare `.build` binary has no bundle id, and each worktree's build has its own executable path.
    static func name(bundleURL: URL, bundleIdentifier: String?, executable: URL) -> String {
        if bundleURL.pathExtension == "app" {
            return bundleIdentifier?.hasSuffix(".dev") == true ? "dev-app" : "app"
        }
        let digest = SHA256.hash(data: Data(executable.resolvingSymlinksInPath().path.utf8))
        return "build-" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
