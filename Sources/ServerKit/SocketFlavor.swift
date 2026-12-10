import CryptoKit
import Foundation

/// Names a build in its socket paths: a relaunch binds the paths its shells hold, and two builds never share one.
public enum SocketFlavor {
    /// This process's flavor.
    public static let current = name(
        bundleURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier,
        executable: ServerIdentity.build)

    /// What every bare build's flavor starts with.
    public static let buildPrefix = "build-"

    /// The flavor of the build at `executable`, whose bundle is `bundleURL` with `bundleIdentifier`. A bare build has
    /// no bundle id, so its flavor hashes its executable's path, which each worktree's build has its own of.
    public static func name(bundleURL: URL, bundleIdentifier: String?, executable: URL) -> String {
        if bundleURL.pathExtension == "app" {
            return bundleIdentifier?.hasSuffix(".dev") == true ? "dev-app" : "app"
        }
        let digest = SHA256.hash(data: Data(executable.resolvingSymlinksInPath().path.utf8))
        return buildPrefix + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
