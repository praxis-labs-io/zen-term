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
}
