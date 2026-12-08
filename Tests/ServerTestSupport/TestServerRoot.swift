import Darwin
import Foundation
import ServerKit
import TerminalKit

/// A test's own zen-server session under `/tmp/zs-<tag>`, with its own socket, state and config, never the user's.
/// Its `owner` file names the test process and server binary, so a later run ends what a cancelled run left behind.
public final class TestServerRoot: Sendable {
    /// The worktree's `bin/build-zenterm-server` output, or `ZENTERM_SERVER_PATH`.
    public static let executable = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["ZENTERM_SERVER_PATH"]
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Server/zenterm-server").standardizedFileURL.path)

    // Short: zen-server refuses a socket path past 104 bytes, and the session folder repeats the tag.
    static let parent = URL(fileURLWithPath: "/tmp")
    static let prefix = "zs-"
    static let ownerFile = "owner"
    private static let sweep: Void = sweepAbandoned(in: parent)

    public let url: URL
    public let endpoint: ServerEndpoint
    /// A hang guard for a wait on the test's own server, which a loaded CI machine answers slowly.
    public static let answerTimeout: Duration = .seconds(20)

    // A connection left open when the server stops starts it again, so `end` closes every one made here.
    @MainActor private var servers: [TerminalServer] = []
    @MainActor private var connections: [ServerConnection] = []

    public var scratch: URL { url.appendingPathComponent("w") }

    /// Ends every root a dead test process left, once per process, then makes this one owned by this process.
    public convenience init() throws {
        _ = Self.sweep
        try self.init(in: Self.parent, owner: getpid())
    }

    init(in parent: URL, owner: pid_t, executable: URL = TestServerRoot.executable) throws {
        let tag = UUID().uuidString.prefix(8).lowercased()
        url = parent.appendingPathComponent(Self.prefix + tag)
        endpoint = Self.endpoint(at: url, tag: String(tag), executable: executable)
        for folder in ["s", "c", "w"] {
            try FileManager.default.createDirectory(
                at: url.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("\(owner)\n\(executable.path)\n".utf8).write(to: url.appendingPathComponent(Self.ownerFile))
    }

    /// A `TerminalServer` on this session, closed by `end`.
    @MainActor
    public func terminalServer() -> TerminalServer {
        let server = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
        servers.append(server)
        return server
    }

    /// A `ServerConnection` to this session, closed by `end`.
    @MainActor
    public func connection() -> ServerConnection {
        let connection = ServerConnection(endpoint: endpoint)
        connections.append(connection)
        return connection
    }

    /// Writes the session's config so its shell is `shell`, a TOML array of argv.
    public func setShell(_ shell: String) throws {
        let folder = url.appendingPathComponent("c/zenterm-server")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("shell = \(shell)\n".utf8).write(to: folder.appendingPathComponent("config.toml"))
    }

    /// The session's `terminals.json` registry. Throws when no session has kept state yet.
    public func terminalsFile() throws -> String {
        let sessions = url.appendingPathComponent("s/zenterm-server")
        guard let session = try FileManager.default.contentsOfDirectory(atPath: sessions.path).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(
            contentsOf: sessions.appendingPathComponent(session).appendingPathComponent("terminals.json"),
            encoding: .utf8)
    }

    /// Runs `hc` with `arguments` on this root's session, off the calling thread, and returns its exit status.
    public func hc(_ arguments: [String]) async throws -> Int32 {
        let process = hcProcess(arguments)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { exited in
            process.terminationHandler = { exited.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                exited.resume(throwing: error)
            }
        }
    }

    /// What `hc` prints for `arguments` with `--json`. Blocks the calling thread while `hc` answers.
    public func hcJSON(_ arguments: [String]) throws -> [String: Any] {
        let process = hcProcess(arguments + ["--json"])
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    /// The pid of the holder the session's programs run under.
    public func holderPID() async throws -> pid_t {
        let process = hcProcess(["server", "status", "--json"])
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let data: Data = try await withCheckedThrowingContinuation { answered in
            process.terminationHandler = { _ in
                answered.resume(returning: output.fileHandleForReading.readDataToEndOfFile())
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                answered.resume(throwing: error)
            }
        }
        let status = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let pid = (status?["holder"] as? [String: Any])?["pid"] as? NSNumber else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return pid.int32Value
    }

    /// An `hc` process with `arguments` on this root's session, not yet run.
    public func hcProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = endpoint.executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
        if let session = endpoint.session { environment["HC_SESSION"] = session }
        process.environment = environment
        return process
    }

    /// Closes every `terminalServer()` and `connection()`, stops every session kept under the root and removes it.
    /// Close any other connection to it first, or that one starts it again.
    /// False when a session did not stop, leaving the root.
    @MainActor
    @discardableResult
    public func end() -> Bool {
        for server in servers { server.close() }
        servers = []
        for connection in connections { connection.close() }
        connections = []
        guard Self.stopSessions(at: url, executable: endpoint.executable) else { return false }
        try? FileManager.default.removeItem(at: url)
        return true
    }

    /// Every zenterm-server process with a file open under the root.
    public func serverProcesses() -> [pid_t] {
        let lsof = Process()
        lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        lsof.arguments = ["-n", "-P", "-F", "pn", "-c", "zenterm-server"]
        let out = Pipe()
        lsof.standardOutput = out
        lsof.standardError = FileHandle.nullDevice
        guard (try? lsof.run()) != nil else { return [] }
        let listing = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        lsof.waitUntilExit()
        let roots = [url.path + "/", "/private" + url.path + "/"]
        var pids: Set<pid_t> = []
        var current: pid_t?
        for line in listing.split(separator: "\n") {
            if line.hasPrefix("p") {
                current = pid_t(line.dropFirst())
            } else if line.hasPrefix("n"), let current, roots.contains(where: { line.dropFirst().hasPrefix($0) }) {
                pids.insert(current)
            }
        }
        return pids.sorted()
    }

    static func endpoint(at root: URL, tag: String, executable: URL) -> ServerEndpoint {
        endpoint(at: root, session: "t\(tag)", executable: executable)
    }

    static func endpoint(at root: URL, session: String, executable: URL) -> ServerEndpoint {
        ServerEndpoint(
            executable: executable, session: session,
            environment: [
                "XDG_STATE_HOME": root.appendingPathComponent("s").path,
                "XDG_CONFIG_HOME": root.appendingPathComponent("c").path,
            ])
    }

    // Only a root whose owner file names a dead process: a root without one, or with a live owner, is never touched.
    // It stops with the binary that started it, since another worktree's pin may refuse this one's.
    static func sweepAbandoned(in parent: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            let root = parent.appendingPathComponent(name)
            guard let owner = try? String(contentsOf: root.appendingPathComponent(ownerFile), encoding: .utf8)
            else { continue }
            let fields = owner.split(separator: "\n").map(String.init)
            guard let pid = fields.first.flatMap({ pid_t($0) }), pid > 0, kill(pid, 0) == -1, errno == ESRCH
            else { continue }
            let recorded = fields.dropFirst().first.map { URL(fileURLWithPath: $0) }
            let binary =
                recorded.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil } ?? executable
            guard stopSessions(at: root, executable: binary) else { continue }
            try? FileManager.default.removeItem(at: root)
        }
    }

    // Every session a test started under the root, its own and any other, such as a worktree build's.
    static func stopSessions(at root: URL, executable: URL) -> Bool {
        let tag = String(root.lastPathComponent.dropFirst(prefix.count))
        let kept = root.appendingPathComponent("s/zenterm-server")
        let sessions = Set(((try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? []) + ["t\(tag)"])
        let stopped = sessions.sorted().map { session in
            (try? endpoint(at: root, session: session, executable: executable).stop()) != nil
        }
        return !stopped.contains(false)
    }
}
