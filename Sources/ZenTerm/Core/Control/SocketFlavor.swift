import CryptoKit
import Foundation

// Names a build in its socket paths: a relaunch binds the paths its shells hold, and two builds never share one.
nonisolated enum SocketFlavor {
    static let current = name(
        bundleURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier,
        executable: ServerIdentity.build)

    static let buildPrefix = "build-"

    // A bare `.build` binary has no bundle id, and each worktree's build has its own executable path.
    static func name(bundleURL: URL, bundleIdentifier: String?, executable: URL) -> String {
        if bundleURL.pathExtension == "app" {
            return bundleIdentifier?.hasSuffix(".dev") == true ? "dev-app" : "app"
        }
        let digest = SHA256.hash(data: Data(executable.resolvingSymlinksInPath().path.utf8))
        return buildPrefix + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
