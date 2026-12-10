import Foundation

/// Which ZenTerm Server a build reaches: the installed app the default session, any other build one of its own.
public enum ServerIdentity {
    /// The session a build of `flavor` reaches, nil for the default session.
    public static func session(flavor: String) -> String? {
        flavor == "app" ? nil : flavor
    }

    /// The server executable bundled with the build at `executable`, whose bundle is `bundleURL`.
    public static func executable(bundleURL: URL, executable: URL) -> URL {
        if bundleURL.pathExtension == "app" {
            return bundleURL.appendingPathComponent(
                "Contents/Library/LoginItems/ZenTerm Server.app/Contents/MacOS/zenterm-server")
        }
        let root =
            worktree(bundleURL: bundleURL, executable: executable)
            ?? executable.resolvingSymlinksInPath().deletingLastPathComponent()
        return root.appendingPathComponent("Server/zenterm-server")
    }

    /// The worktree a bare build sits in, nil for an app.
    public static func worktree(bundleURL: URL, executable: URL) -> URL? {
        guard bundleURL.pathExtension != "app" else { return nil }
        let components = executable.resolvingSymlinksInPath().pathComponents
        return components.lastIndex(of: ".build").map {
            URL(fileURLWithPath: NSString.path(withComponents: Array(components[..<$0])))
        }
    }

    /// This process's executable.
    public static var build: URL { Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]) }

    /// The state folder of `session`, nil for the default session, under `environment`'s HOME or XDG_STATE_HOME.
    /// zen-server has no command that names it, so this repeats its layout, and a test pins it.
    public static func stateFolder(of session: String?, environment: [String: String]) -> URL {
        let home =
            environment["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let stateHome =
            environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".local/state")
        return stateHome.appendingPathComponent("zenterm-server").appendingPathComponent(session ?? "default")
    }
}
