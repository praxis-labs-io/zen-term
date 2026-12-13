import Foundation

public struct AgentSetupError: Error, Equatable, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    static func malformed(_ url: URL, _ problem: String) -> AgentSetupError {
        AgentSetupError(message: "\(url.path) \(problem), so setup left it as it is. Fix it, then run setup again.")
    }

    static func unwritable(_ url: URL, _ error: Error) -> AgentSetupError {
        AgentSetupError(message: "Couldn't write \(url.path): \(error.localizedDescription)")
    }

    static func unreadable(_ url: URL, _ error: Error) -> AgentSetupError {
        AgentSetupError(message: "Couldn't read \(url.path): \(error.localizedDescription)")
    }
}
