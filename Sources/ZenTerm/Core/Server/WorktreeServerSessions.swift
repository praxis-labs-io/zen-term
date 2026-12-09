import AppLog
import ControlProtocol
import Darwin
import Foundation
import ServerKit
import TerminalKit

// The zen-server sessions a worktree's own builds start, ended when its folder and server binary go.
nonisolated enum WorktreeServerSessions {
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
            let executable = ServerIdentity.executable(bundleURL: build.deletingLastPathComponent(), executable: build)
            end(build, stoppingWith: executable, environment: environment)
        }
    }

    // The launch sweep runs off main, since `hc server stop` blocks.
    static func sweepAtLaunch(recording session: String?) {
        let build = ServerIdentity.build
        let bundleURL = Bundle.main.bundleURL
        let environment = environment
        DispatchQueue.global(qos: .utility).async {
            let executable = ServerIdentity.executable(bundleURL: bundleURL, executable: build)
            if let session, session.hasPrefix(SocketFlavor.buildPrefix) {
                record(build, session: session, environment: environment)
            }
            endOrphaned(stoppingWith: executable, environment: environment, instances: ControlEndpoint.directory)
        }
    }

    // zen-server records nothing of the build a session serves, so the build names itself beside the session's state.
    static func record(_ build: URL, session: String, environment: [String: String]) {
        let state = ServerIdentity.stateFolder(of: session, environment: environment)
        try? FileManager.default.createDirectory(
            at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data(build.resolvingSymlinksInPath().path.utf8).write(
            to: state.appendingPathComponent(buildRecordName), options: .atomic)
    }

    // A worktree another tool removed leaves its build's session running, with no binary left to stop it.
    static func endOrphaned(stoppingWith executable: URL, environment: [String: String], instances: URL) {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return }
        let sessions = ServerIdentity.stateFolder(of: SocketFlavor.buildPrefix, environment: environment)
            .deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
        for name in names.sorted() where name.hasPrefix(SocketFlavor.buildPrefix) {
            let record = sessions.appendingPathComponent(name).appendingPathComponent(buildRecordName)
            guard let path = try? String(contentsOf: record, encoding: .utf8) else { continue }
            let build = URL(fileURLWithPath: path)
            guard flavor(of: build) == name, isGone(build),
                !FlavorInstances.isHeld(path: FlavorInstances.lockPath(of: name, in: instances))
            else { continue }
            Log.info("ending server session \(name), whose build is gone", category: .server)
            end(build, stoppingWith: executable, environment: environment)
        }
    }

    private static func end(_ build: URL, stoppingWith executable: URL, environment: [String: String]) {
        for log in LogFileSink.standard(flavor: flavor(of: build)).fileURLs {
            try? FileManager.default.removeItem(at: log)
        }
        guard let session = session(of: build), FileManager.default.isExecutableFile(atPath: executable.path) else {
            return
        }
        do {
            try TerminalServer.stop(executable: executable, session: session, environment: environment)
            try? FileManager.default.removeItem(at: ServerIdentity.stateFolder(of: session, environment: environment))
        } catch {
            Log.error("could not stop server session \(session): \(error.localizedDescription)", category: .server)
        }
    }

    // A clean leaves the worktree, and the next build of it reattaches to the session, so only a gone worktree counts.
    private static func isGone(_ build: URL) -> Bool {
        let root =
            ServerIdentity.worktree(bundleURL: build.deletingLastPathComponent(), executable: build)
            ?? build.deletingLastPathComponent()
        return WorktreeStore.isOnAPresentVolume(root, on: .thisMac)
            && !FileManager.default.fileExists(atPath: build.path)
            && !FileManager.default.fileExists(atPath: root.path)
    }

    static let buildRecordName = "zenterm-build"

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
        await removeState(at: state)
    }

    @concurrent
    private static func removeState(at folder: URL) async {
        try? FileManager.default.removeItem(at: folder)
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
