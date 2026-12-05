import Foundation
import TerminalKit

// Which ZenTerm Server a build reaches: the installed app the default session, any other build one of its own.
enum ServerIdentity {
    static func session(flavor: String) -> String? {
        flavor == "app" ? nil : flavor
    }

    static func executable(bundleURL: URL, executable: URL) -> URL {
        if bundleURL.pathExtension == "app" {
            return bundleURL.appendingPathComponent(
                "Contents/Library/LoginItems/ZenTerm Server.app/Contents/MacOS/zenterm-server")
        }
        let root =
            worktree(bundleURL: bundleURL, executable: executable)
            ?? executable.resolvingSymlinksInPath().deletingLastPathComponent()
        return root.appendingPathComponent("Server/zenterm-server")
    }

    // A bare build sits somewhere under the worktree's `.build`, whose depth depends on the SwiftPM version.
    static func worktree(bundleURL: URL, executable: URL) -> URL? {
        guard bundleURL.pathExtension != "app" else { return nil }
        let components = executable.resolvingSymlinksInPath().pathComponents
        return components.lastIndex(of: ".build").map {
            URL(fileURLWithPath: NSString.path(withComponents: Array(components[..<$0])))
        }
    }

    static var build: URL { Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]) }

    @MainActor
    static func current() -> TerminalServer {
        TerminalServer(
            executable: executable(bundleURL: Bundle.main.bundleURL, executable: build),
            session: session(flavor: SocketFlavor.current))
    }
}
