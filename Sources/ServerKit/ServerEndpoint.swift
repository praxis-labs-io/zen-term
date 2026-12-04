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
        let process = Process()
        process.executableURL = executable
        process.arguments = ["server", "stop"]
        var environment = ProcessInfo.processInfo.environment.merging(self.environment) { $1 }
        if let session { environment["HC_SESSION"] = session }
        process.environment = environment
        let printed = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = printed
        do {
            try process.run()
        } catch {
            throw ServerError.stopFailed(detail: error.localizedDescription)
        }
        let detail = printed.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: detail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ServerError.stopFailed(
                detail: text.isEmpty ? "hc server stop exited with \(process.terminationStatus)" : text)
        }
    }
}
