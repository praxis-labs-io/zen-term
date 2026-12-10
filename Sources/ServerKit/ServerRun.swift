import Foundation

/// What a `terminal.run` answers: the terminal it started, how its first task went and how its wait ended.
public struct ServerRun: Decodable, Sendable {
    /// Whether a first task went in, and why not when it did not.
    public struct FirstTask: Decodable, Equatable, Sendable {
        public let sent: Bool
        /// `blocked`, `not_ready` or `no_status` when it was not sent.
        public let kind: String?

        public init(sent: Bool, kind: String? = nil) {
            self.sent = sent
            self.kind = kind
        }
    }

    public let terminal: ServerTerminal
    /// Nil when the run had no task.
    public let firstTask: FirstTask?
    /// Nil when the run did not wait.
    public let wait: ServerWait?

    private enum CodingKeys: String, CodingKey {
        case wait
        case firstTask = "first_message"
    }

    public init(from decoder: Decoder) throws {
        terminal = try ServerTerminal(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        firstTask = try c.decodeIfPresent(FirstTask.self, forKey: .firstTask)
        wait = try c.decodeIfPresent(ServerWait.self, forKey: .wait)
    }
}
