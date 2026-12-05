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
