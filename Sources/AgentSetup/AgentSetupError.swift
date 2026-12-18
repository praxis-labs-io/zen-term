import Foundation

public struct AgentSetupError: Error, Equatable, Sendable {
    public let message: String
    let isMalformed: Bool

    public init(message: String) {
        self.init(message: message, isMalformed: false)
    }

    private init(message: String, isMalformed: Bool) {
        self.message = message
        self.isMalformed = isMalformed
    }

    static func malformed(_ url: URL, _ problem: String) -> AgentSetupError {
        AgentSetupError(
            message: "\(url.path) \(problem), so setup left it as it is. Fix it, then run setup again.",
            isMalformed: true)
    }

    static func unwritable(_ url: URL, _ error: Error) -> AgentSetupError {
        AgentSetupError(message: "Couldn't write \(url.path): \(error.localizedDescription)")
    }

    static func unverified(_ url: URL) -> AgentSetupError {
        AgentSetupError(message: "\(url.path) changed while setup wrote it. Run setup again.")
    }

    static func unreadable(_ url: URL, _ error: Error) -> AgentSetupError {
        AgentSetupError(message: "Couldn't read \(url.path): \(error.localizedDescription)")
    }
}
