import AppLog
import Darwin
import Foundation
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
        ServerIdentity.session(flavor: flavor(of: build))
    }

    static func flavor(of build: URL) -> String {
        SocketFlavor.name(bundleURL: build.deletingLastPathComponent(), bundleIdentifier: nil, executable: build)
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
            for log in LogFileSink.standard(flavor: flavor(of: build)).fileURLs {
                try? FileManager.default.removeItem(at: log)
            }
            guard let session = session(of: build) else { continue }
            let executable = ServerIdentity.executable(bundleURL: build.deletingLastPathComponent(), executable: build)
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { continue }
            do {
                try TerminalServer.stop(executable: executable, session: session, environment: environment)
                try? FileManager.default.removeItem(
                    at: ServerIdentity.stateFolder(of: session, environment: environment))
            } catch {
                Log.error(
                    "could not stop server session \(session): \(error.localizedDescription)", category: .server)
            }
        }
    }

    // Removal leaves a running build's session to it, so a build whose worktree is gone ends that session itself.
    @MainActor
    static func endIfWorktreeGone(
        _ server: TerminalServer, build: URL, bundleURL: URL, session: String?, environment: [String: String]
    ) async {
        guard let session, worktreeIsGone(build: build, bundleURL: bundleURL) else { return }
        do {
            try await server.stopServer(within: quitStopBudget)
        } catch {
            return Log.error(
                "could not stop server session \(session): \(error.localizedDescription)", category: .server)
        }
        let state = ServerIdentity.stateFolder(of: session, environment: environment)
        await Task.detached { try? FileManager.default.removeItem(at: state) }.value
    }

    // The last instance of a build whose worktree is gone ends its session at quit, so no server keeps its panes.
    @MainActor
    static func serverKeptByQuit(
        _ server: TerminalServer?, build: URL, bundleURL: URL, session: String?, isOnlyInstance: Bool
    ) -> TerminalServer? {
        session != nil && isOnlyInstance && worktreeIsGone(build: build, bundleURL: bundleURL) ? nil : server
    }

    private static func worktreeIsGone(build: URL, bundleURL: URL) -> Bool {
        guard let worktree = ServerIdentity.worktree(bundleURL: bundleURL, executable: build) else { return false }
        return !FileManager.default.fileExists(atPath: worktree.path)
    }

    // zen-server gives its programs 6 seconds to end before it exits.
    static let quitStopBudget: TimeInterval = 10
}
