import AppLog
import Darwin
import Foundation
import ServerKit
import TerminalKit

// The zen-server sessions a worktree's own builds start, ended when its folder and server binary go.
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
        let layouts =
            triples.flatMap { triple in ["debug", "release"].map { "\(triple)/\($0)/ZenTerm" } }
            + ["out/Products/Debug/ZenTerm", "out/Products/Release/ZenTerm"]
        let binaries = layouts.map { products.appendingPathComponent($0).resolvingSymlinksInPath() }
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

    // A running build reconnects to a stopped session and starts it again, so its session is left to it.
    static func runningExecutables() -> Set<String> {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) * 2)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var paths: Set<String> = []
        for pid in pids.prefix(Int(max(count, 0))) where proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            guard path.hasSuffix("/ZenTerm") else { continue }
            paths.insert(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        }
        return paths
    }

    // Blocks on `hc server stop`, so it runs off main with the rest of the removal.
    static func end(in worktree: URL) {
        let environment = environment
        let running = runningExecutables()
        for build in builds(in: worktree) where !running.contains(build.path) {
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

    // Removal leaves a running build's session to it, so a build whose worktree is gone ends that session itself.
    // A session it cannot reach has no server left that any build can start, so its state goes either way.
    @MainActor
    static func endIfWorktreeGone(
        _ server: TerminalServer, build: URL, bundleURL: URL, session: String?, environment: [String: String]
    ) async {
        guard let session, worktreeIsGone(build: build, bundleURL: bundleURL) else { return }
        do {
            try await server.stopServer(within: quitStopBudget)
            try? FileManager.default.removeItem(at: stateFolder(of: session, environment: environment))
        } catch ServerError.launchFailed {
            try? FileManager.default.removeItem(at: stateFolder(of: session, environment: environment))
        } catch {
            Log.error("could not stop server session \(session): \(error.localizedDescription)", category: .server)
        }
    }

    // A build whose worktree is gone ends its session at quit, so no server keeps its panes running past it.
    @MainActor
    static func serverKeptByQuit(
        _ server: TerminalServer?, build: URL, bundleURL: URL, session: String?
    ) -> TerminalServer? {
        session != nil && worktreeIsGone(build: build, bundleURL: bundleURL) ? nil : server
    }

    private static func worktreeIsGone(build: URL, bundleURL: URL) -> Bool {
        guard let worktree = ServerIdentity.worktree(bundleURL: bundleURL, executable: build) else { return false }
        return !FileManager.default.fileExists(atPath: worktree.path)
    }

    // zen-server gives its programs 6 seconds to end before it exits.
    static let quitStopBudget: TimeInterval = 10
}
