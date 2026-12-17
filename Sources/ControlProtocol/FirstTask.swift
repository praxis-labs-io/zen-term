/// Whether `zen pane run` sent its task, and why not when it did not.
public struct FirstTask: Codable, Equatable, Sendable {
    public let sent: Bool
    public let reason: Reason?
    /// True while ZenTerm Server keeps it, to send once the agent is ready. Sending it again would deliver it twice.
    public let kept: Bool?
    /// Why the server gave it up, as a clause, when it was not sent and is not kept.
    public let why: String?
    /// The last lines on the screen when it was not sent, such as the prompt the agent waits at.
    public let text: String?

    public init(sent: Bool, reason: Reason? = nil, kept: Bool? = nil, why: String? = nil, text: String? = nil) {
        self.sent = sent
        self.reason = reason
        self.kept = kept
        self.why = why
        self.text = text
    }

    public static let delivered = FirstTask(sent: true)

    public static func held(_ reason: Reason) -> FirstTask { FirstTask(sent: false, reason: reason) }

    /// `notReady`: the program failed, was working or exited. `blocked`: it was waiting on the person.
    /// `noStatus`: it sent no status report in time.
    public enum Reason: String, Codable, Sendable {
        case notReady = "not_ready"
        case blocked
        case noStatus = "no_status"
    }
}
