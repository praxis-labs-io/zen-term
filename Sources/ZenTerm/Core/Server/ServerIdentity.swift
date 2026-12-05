import Foundation
import TerminalKit

// Which ZenTerm Server a build reaches: the installed app the default session, any other build one of its own.
enum ServerIdentity {
    static func session(flavor: String) -> String? {
        flavor == "app" ? nil : flavor
    }

    // A bare build sits somewhere under the worktree's `.build`, whose depth depends on the SwiftPM version.
    static func executable(bundleURL: URL, executable: URL) -> URL {
        if bundleURL.pathExtension == "app" {
            return bundleURL.appendingPathComponent(
                "Contents/Library/LoginItems/ZenTerm Server.app/Contents/MacOS/zenterm-server")
        }
        let binary = executable.resolvingSymlinksInPath()
        let components = binary.pathComponents
        let root =
            components.lastIndex(of: ".build").map {
                URL(fileURLWithPath: NSString.path(withComponents: Array(components[..<$0])))
            } ?? binary.deletingLastPathComponent()
        return root.appendingPathComponent("Server/zenterm-server")
    }

    @MainActor
    static func current() -> TerminalServer {
        TerminalServer(
            executable: executable(
                bundleURL: Bundle.main.bundleURL,
                executable: Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])),
            session: session(flavor: SocketFlavor.current))
    }
}
