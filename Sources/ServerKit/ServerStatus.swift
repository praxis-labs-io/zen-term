import Foundation

/// What `hc server status` reports about a session's running core.
public struct ServerStatus: Decodable, Equatable, Sendable {
    /// One of the processes that run the session's programs.
    public struct Holder: Decodable, Equatable, Sendable {
        public let pid: Int32
        /// False for a holder of an earlier core's build, which runs its terminals to their end and takes no new one.
        public let current: Bool
        public let terminals: Int
    }

    public let version: String
    public let pid: Int32
    public let uptimeMilliseconds: UInt64
    /// Live terminals.
    public let live: Int
    public let holders: [Holder]

    private enum CodingKeys: String, CodingKey {
        case version, pid, live, holders
        case uptimeMilliseconds = "uptime_ms"
    }
}

extension ServerStatus {
    /// The lines a diagnostics export carries: the core, whether it is the bundled server, and each holder.
    public func report(comparison: Result<ServerSkew?, Error>, executable: String?) -> String {
        let source =
            switch comparison {
            case .success(nil): "the bundled server"
            case .success(.version(_, let bundled)): "not the bundled server, which is version \(bundled)"
            case .success(.executable(let running, let bundled)):
                running == bundled
                    ? "the file an install replaced there, not the bundled server"
                    : "not the bundled server at \(bundled)"
            case .failure(let error): "not compared with the bundled server: \(error.localizedDescription)"
            }
        let holderLines = holders.map { holder in
            let role = holder.current ? "current" : "draining"
            return "  - pid \(holder.pid): \(role), \(holder.terminals) live terminals"
        }
        let lines =
            [
                "- Server: running, version \(version), core pid \(pid), up \(uptimeMilliseconds / 1000) s",
                "- Core executable: \(executable ?? "gone or unreadable") (\(source))",
                "- Live terminals: \(live)",
                "- Holders: \(holders.count)",
            ] + holderLines
        return lines.joined(separator: "\n")
    }
}
