import AppLog
import Foundation
import ServerKit

#if canImport(Darwin)
    import Darwin
#endif

// The zen-server sessions a worktree's own builds start, ended when its folder and server binary go.
public nonisolated enum WorktreeServerSessions {
    #if DEBUG
        nonisolated(unsafe) static var environmentOverrideForTesting: [String: String]?
    #endif

    public static var environment: [String: String] {
        #if DEBUG
            if let environmentOverrideForTesting { return environmentOverrideForTesting }
        #endif
        return ProcessInfo.processInfo.environment
    }

    public static func builds(in worktree: URL) -> [URL] {
        let products = worktree.appendingPathComponent(".build")
        let triples = (try? FileManager.default.contentsOfDirectory(atPath: products.path)) ?? []
        let layouts =
            triples.flatMap { triple in ["debug", "release"].map { "\(triple)/\($0)/ZenTerm" } }
            + ["out/Products/Debug/ZenTerm", "out/Products/Release/ZenTerm"]
        let binaries = layouts.map { products.appendingPathComponent($0).resolvingSymlinksInPath() }
        return Set(binaries.filter { FileManager.default.isExecutableFile(atPath: $0.path) }.map(\.path))
            .sorted().map { URL(fileURLWithPath: $0) }
    }

    public static func session(of build: URL) -> String? {
        ServerIdentity.session(flavor: flavor(of: build))
    }

    public static func flavor(of build: URL) -> String {
        SocketFlavor.name(bundleURL: build.deletingLastPathComponent(), bundleIdentifier: nil, executable: build)
    }

    // A running build reconnects to a stopped session and starts it again, so its session is left to it.
    public static func runningExecutables() -> Set<String> {
        var paths: Set<String> = []
        for pid in processIDs() {
            guard let path = RunningExecutable.path(of: pid), path.hasSuffix("/ZenTerm") else { continue }
            paths.insert(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        }
        return paths
    }

    private static func processIDs() -> [Int32] {
        #if canImport(Darwin)
            let capacity = proc_listallpids(nil, 0)
            guard capacity > 0 else { return [] }
            var pids = [pid_t](repeating: 0, count: Int(capacity) * 2)
            let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            return Array(pids.prefix(Int(max(count, 0))))
        #else
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
            return entries.compactMap { Int32($0) }
        #endif
    }

    // Blocks on `hc server stop`, so it runs off main with the rest of the removal.
    public static func end(in worktree: URL) {
        let environment = environment
        let running = runningExecutables()
        for build in builds(in: worktree) where !running.contains(build.path) {
            let executable = ServerIdentity.executable(bundleURL: build.deletingLastPathComponent(), executable: build)
            end(build, stoppingWith: executable, environment: environment)
        }
    }

    public static func end(_ build: URL, stoppingWith executable: URL, environment: [String: String]) {
        for log in LogFileSink.standard(flavor: flavor(of: build)).fileURLs {
            try? FileManager.default.removeItem(at: log)
        }
        guard let session = session(of: build), FileManager.default.isExecutableFile(atPath: executable.path) else {
            return
        }
        do {
            try ServerEndpoint(executable: executable, session: session, environment: environment).stop()
            try? FileManager.default.removeItem(at: ServerIdentity.stateFolder(of: session, environment: environment))
        } catch {
            Log.error("could not stop server session \(session): \(error.localizedDescription)", category: .server)
        }
    }
}
