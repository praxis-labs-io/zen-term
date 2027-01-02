import Foundation

/// Where zen-server lives: the `hc` executable, the session to reach, and environment the server starts with.
public struct ServerEndpoint: Sendable, Equatable {
    public var executable: URL
    public var session: String?
    public var environment: [String: String]
    var queryTimeout = ServerEndpoint.defaultQueryTimeout

    public init(executable: URL, session: String? = nil, environment: [String: String] = [:]) {
        self.executable = executable
        self.session = session
        self.environment = environment
    }

    var connectArguments: [String] {
        ["connect"] + (session.map { ["--session", $0] } ?? [])
    }

    /// Stops the session's server and returns once it has exited, or at once when none runs. Blocks the calling
    /// thread. A connection still open to the session starts it again, so close every one first.
    /// Throws `stopFailed` when `hc server stop` cannot run or fails.
    public func stop() throws {
        do {
            _ = try run(["server", "stop"])
        } catch ServerError.commandFailed(_, let detail) {
            throw ServerError.stopFailed(detail: detail)
        }
    }

    /// The session's running core, which this starts when none runs. Blocks the calling thread.
    /// Throws `commandFailed` when `hc server status` cannot run, fails or prints something unreadable.
    public func status() throws -> ServerStatus {
        try status(onLaunch: nil)
    }

    func status(onLaunch: ((Process) -> Void)?) throws -> ServerStatus {
        let printed = try run(["server", "status", "--json"], within: queryTimeout, onLaunch: onLaunch)
        return try Self.decodeStatus(printed, command: "server status")
    }

    /// Replaces the session's core with one started from this executable and returns the new core. Programs keep
    /// running in their holders. Blocks the calling thread. Throws `commandFailed` as `status` does.
    public func restart() throws -> ServerStatus {
        try restart(onLaunch: nil)
    }

    func restart(onLaunch: ((Process) -> Void)?) throws -> ServerStatus {
        try Self.decodeStatus(try run(["server", "restart", "--json"], onLaunch: onLaunch), command: "server restart")
    }

    /// The version of the server this executable starts. Blocks the calling thread.
    /// Throws `commandFailed` when `hc --version` cannot run or prints no version.
    public func bundledVersion() throws -> String {
        let printed = String(decoding: try run(["--version"], within: queryTimeout), as: UTF8.self)
        guard let version = Self.version(inVersionLine: printed) else {
            throw ServerError.commandFailed(command: "--version", detail: "it printed no version")
        }
        return version
    }

    /// The commit the server this executable starts was built from, or nil when its build names none. Blocks the
    /// calling thread. Throws `commandFailed` when `hc --version` cannot run.
    public func bundledBuild() throws -> String? {
        Self.build(inVersionLine: String(decoding: try run(["--version"], within: queryTimeout), as: UTF8.self))
    }

    // `hc --version` prints `hc <version>`, and a stamped build appends ` (build <commit>)`.
    static func version(inVersionLine printed: String) -> String? {
        printed.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init)
    }

    static func build(inVersionLine printed: String) -> String? {
        guard let start = printed.range(of: "(build ") else { return nil }
        let rest = printed[start.upperBound...]
        guard let end = rest.firstIndex(of: ")") else { return nil }
        let commit = rest[..<end].trimmingCharacters(in: .whitespaces)
        return commit.isEmpty ? nil : commit
    }

    /// Why `status`'s core is not the server this executable starts, or nil when it is. Blocks the calling thread.
    /// Throws what `bundledVersion` throws.
    public func skew(
        of status: ServerStatus, executableOf: (Int32) -> RunningExecutable = RunningExecutable.init(of:)
    ) throws -> ServerSkew? {
        ServerSkew.between(
            status, bundledVersion: try bundledVersion(), bundledExecutable: executable, executableOf: executableOf)
    }

    /// What a diagnostics export says about the session's server: `ServerStatus.report`, or why it gave none.
    /// Starts the server when none runs, so a core up for 0 s was not running before. Blocks the calling thread.
    public func statusReport(executableOf: (Int32) -> RunningExecutable = RunningExecutable.init(of:)) -> String {
        let status: ServerStatus
        do {
            status = try self.status()
        } catch {
            return "- Server: not reachable: \(error.localizedDescription)"
        }
        let running = executableOf(status.pid)
        let comparison = Result { try skew(of: status, executableOf: { _ in running }) }
        return status.report(comparison: comparison, executable: running.path)
    }

    private static func decodeStatus(_ printed: Data, command: String) throws -> ServerStatus {
        do {
            return try JSONDecoder().decode(ServerStatus.self, from: printed)
        } catch {
            throw ServerError.commandFailed(command: command, detail: "unreadable status: \(error)")
        }
    }

    // zen-server waits 30 seconds for a core to exit, so a command still running past this is stuck.
    static let commandTimeout: TimeInterval = 60

    // `hc` waits on a core that accepts and never answers for as long as it is let, and every pane waits behind it.
    static let defaultQueryTimeout: TimeInterval = 5

    func run(
        _ arguments: [String], within timeout: TimeInterval = ServerEndpoint.commandTimeout,
        until moving: (any CommandDeadline)? = nil,
        adding added: [String: String] = [:], onLaunch: ((Process) -> Void)? = nil
    ) throws -> Data {
        let command = arguments.joined(separator: " ")
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment.merging(self.environment) { $1 }.merging(added) { $1 }
        if let session { environment["HC_SESSION"] = session }
        process.environment = environment
        let printed = Pipe()
        let failed = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = printed
        process.standardError = failed
        let exited = DispatchGroup()
        exited.enter()
        process.terminationHandler = { _ in exited.leave() }
        do {
            try process.run()
        } catch {
            throw ServerError.commandFailed(command: command, detail: error.localizedDescription)
        }
        onLaunch?(process)
        let fixed = DispatchTime.now() + timeout
        let deadline = { moving?.ends() ?? fixed }
        let (output, detail, reachedEnd) = Self.drain(printed, failed, until: deadline)
        guard reachedEnd, Self.wait(for: exited, until: deadline) else {
            let hasExited = !process.isRunning
            if !hasExited { Self.stop(process) }
            if moving?.isCancelled == true { throw CancellationError() }
            let said = String(decoding: detail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let reason =
                hasExited
                ? "hc \(command) exited, but a process it started kept its output open"
                : "hc \(command) did not finish within \(Int(timeout)) seconds"
            throw ServerError.commandFailed(command: command, detail: said.isEmpty ? reason : "\(reason): \(said)")
        }
        guard process.terminationStatus == 0 else {
            let text = String(decoding: detail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let exited = "hc \(command) exited with \(process.terminationStatus)"
            throw ServerError.commandFailed(command: command, detail: text.isEmpty ? exited : text)
        }
        return output
    }

    // The calling thread reads both pipes, so no worker blocks on them and output written before the deadline is kept.
    private static func drain(
        _ printed: Pipe, _ failed: Pipe, until deadline: () -> DispatchTime
    ) -> (output: Data, detail: Data, reachedEnd: Bool) {
        var pipes = [printed, failed].map {
            pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        }
        var received = [Data(), Data()]
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var isPastDeadline = false
        while pipes.contains(where: { $0.fd >= 0 }) {
            let wait = isPastDeadline ? 0 : min(milliseconds(until: deadline()), Self.deadlineCheck)
            let ready = poll(&pipes, nfds_t(pipes.count), wait)
            if ready < 0, errno == EINTR { continue }
            if ready < 0 { break }
            for index in pipes.indices where pipes[index].fd >= 0 && pipes[index].revents != 0 {
                let count = read(pipes[index].fd, &buffer, buffer.count)
                if count > 0 {
                    received[index].append(contentsOf: buffer[0..<count])
                } else if count == 0 || errno != EINTR {
                    pipes[index].fd = -1
                }
            }
            if isPastDeadline { break }
            if ready == 0, DispatchTime.now() >= deadline() { isPastDeadline = true }
        }
        return (received[0], received[1], pipes.allSatisfy { $0.fd < 0 })
    }

    // `hc` leads its own process group, as `Process` starts it, so the signal also ends the ssh it is waiting on.
    private static func stop(_ process: Process) {
        let pid = process.processIdentifier
        if getpgid(pid) == pid { killpg(pid, SIGTERM) } else { process.terminate() }
    }

    // A deadline can move while the command runs, so a wait wakes this often to read it again.
    private static let deadlineCheck: Int32 = 1000

    private static func wait(for exited: DispatchGroup, until deadline: () -> DispatchTime) -> Bool {
        while true {
            let end = deadline()
            let step = DispatchTime.now() + .milliseconds(Int(deadlineCheck))
            if exited.wait(timeout: min(end, step)) == .success { return true }
            if DispatchTime.now() >= deadline() { return false }
        }
    }

    private static func milliseconds(until deadline: DispatchTime) -> Int32 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard deadline.uptimeNanoseconds > now else { return 0 }
        return Int32(min((deadline.uptimeNanoseconds - now + 999_999) / 1_000_000, UInt64(Int32.max)))
    }
}
