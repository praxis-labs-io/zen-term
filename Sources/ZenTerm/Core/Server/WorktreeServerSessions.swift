import AppLog
import Foundation
import TerminalKit

// The zen-server sessions a worktree's own builds start, ended before its folder and server binary go.
enum WorktreeServerSessions {
    #if DEBUG
        nonisolated(unsafe) static var environmentOverrideForTesting: [String: String]?
    #endif

    static var environment: [String: String] {
        #if DEBUG
            if let environmentOverrideForTesting { return environmentOverrideForTesting }
        #endif
        return ProcessInfo.processInfo.environment
    }

    static func builds(in worktree: URL) -> [URL] {
        let products = worktree.appendingPathComponent(".build")
        let triples = (try? FileManager.default.contentsOfDirectory(atPath: products.path)) ?? []
        let binaries = triples.flatMap { triple in
            ["debug", "release"].map {
                products.appendingPathComponent(triple).appendingPathComponent($0).appendingPathComponent("ZenTerm")
                    .resolvingSymlinksInPath()
            }
        }
        return Set(binaries.filter { FileManager.default.isExecutableFile(atPath: $0.path) }.map(\.path))
            .sorted().map { URL(fileURLWithPath: $0) }
    }

    static func session(of build: URL) -> String? {
        ServerIdentity.session(
            flavor: SocketFlavor.name(
                bundleURL: build.deletingLastPathComponent(), bundleIdentifier: nil, executable: build))
    }

    // zen-server has no command that removes a session's state, so this repeats its layout; a test pins it.
    static func stateFolder(of session: String, environment: [String: String]) -> URL {
        let home =
            environment["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let stateHome =
            environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".local/state")
        return stateHome.appendingPathComponent("zenterm-server").appendingPathComponent(session)
    }

    // Blocks on `hc server stop`, so it runs off main with the rest of the removal.
    static func end(in worktree: URL) {
        let environment = environment
        for build in builds(in: worktree) {
            guard let session = session(of: build) else { continue }
            let executable = ServerIdentity.executable(bundleURL: build.deletingLastPathComponent(), executable: build)
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { continue }
            do {
                try TerminalServer.stop(executable: executable, session: session, environment: environment)
                try? FileManager.default.removeItem(at: stateFolder(of: session, environment: environment))
            } catch {
                Log.error(
                    "could not stop server session \(session): \(error.localizedDescription)", category: .server)
            }
        }
    }
}
