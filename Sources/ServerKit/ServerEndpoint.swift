import Foundation

/// Where zen-server lives: the `hc` executable, the session to reach, and environment the server starts with.
public struct ServerEndpoint: Sendable, Equatable {
    public var executable: URL
    public var session: String?
    public var environment: [String: String]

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
        try Self.decodeStatus(try run(["server", "status", "--json"], onLaunch: onLaunch), command: "server status")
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
        let printed = String(decoding: try run(["--version"]), as: UTF8.self)
        guard let version = printed.split(whereSeparator: \.isWhitespace).last else {
            throw ServerError.commandFailed(command: "--version", detail: "it printed no version")
        }
        return String(version)
    }

    /// Why `status`'s core is not the server this executable starts, or nil when it is. Blocks the calling thread.
    /// Throws what `bundledVersion` throws.
    public func skew(of status: ServerStatus, executableOf: (Int32) -> String? = ServerSkew.executable(of:)) throws
        -> ServerSkew?
    {
        ServerSkew.between(
            status, bundledVersion: try bundledVersion(), bundledExecutable: executable, executableOf: executableOf)
    }

    /// What a diagnostics export says about the session's server: `ServerStatus.report`, or why it gave none.
    /// Starts the server when none runs, so a core up for 0 s was not running before. Blocks the calling thread.
    public func statusReport(executableOf: (Int32) -> String? = ServerSkew.executable(of:)) -> String {
        do {
            let status = try status()
            return status.report(
                skew: try skew(of: status, executableOf: executableOf), executable: executableOf(status.pid))
        } catch {
            return "- Server: not reachable: \(error.localizedDescription)"
        }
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

    private func run(_ arguments: [String], onLaunch: ((Process) -> Void)? = nil) throws -> Data {
        let command = arguments.joined(separator: " ")
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment.merging(self.environment) { $1 }
        if let session { environment["HC_SESSION"] = session }
        process.environment = environment
        let printed = Pipe()
        let failed = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = printed
        process.standardError = failed
        do {
            try process.run()
        } catch {
            throw ServerError.commandFailed(command: command, detail: error.localizedDescription)
        }
        onLaunch?(process)
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.commandTimeout, execute: deadline)
        defer { deadline.cancel() }
        var detail = Data()
        let reading = DispatchGroup()
        DispatchQueue.global().async(group: reading) { detail = failed.fileHandleForReading.readDataToEndOfFile() }
        let output = printed.fileHandleForReading.readDataToEndOfFile()
        reading.wait()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: detail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let exited = "hc \(command) exited with \(process.terminationStatus)"
            throw ServerError.commandFailed(command: command, detail: text.isEmpty ? exited : text)
        }
        return output
    }
}
