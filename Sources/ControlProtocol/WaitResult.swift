/// Why `pane.wait` answered, with `pane` as `pane.get` reports it or the caller's `children`. On `exited`, when known:
/// `exitCode`, the last lines as `text`, `outputFile`, the path of a `zen pane run` pane's saved output, and
/// `endedByUser`, `quit` or `close` when a person ended the program. `timeoutCapped` is the seconds waited when the
/// asked timeout was longer. `from` is the address of the terminal whose message ended the wait, absent when a person
/// typed it, and `fromName` its pane's name, when it has one. `page.wait` answers `url` with the `url` the page went to, `message` with the JSON
/// `value` the page sent, or `closed` when it closed first.
public struct WaitResult: ControlPayload, Equatable {
    public let reason: WaitReason
    public let exitCode: Int?
    public let text: String?
    public let outputFile: String?
    public let endedByUser: String?
    public let pane: ListResult.Pane?
    /// The URL a page went to, for `url`.
    public let url: String?
    /// The JSON value a page sent, for `message`.
    public let value: JSONValue?
    /// The sender's terminal address, when a terminal's message reached the caller.
    public let from: String?
    public let fromName: String?
    public let children: [Child]?
    public private(set) var timeoutCapped: Int?

    public init(
        reason: WaitReason, exitCode: Int? = nil, text: String? = nil, outputFile: String? = nil,
        endedByUser: String? = nil, url: String? = nil, value: JSONValue? = nil, from: String? = nil,
        fromName: String? = nil, pane: ListResult.Pane
    ) {
        self.reason = reason
        self.exitCode = exitCode
        self.text = text
        self.outputFile = outputFile
        self.url = url
        self.value = value
        self.from = from
        self.fromName = fromName
        self.endedByUser = endedByUser
        self.pane = pane
        children = nil
    }

    public init(reason: WaitReason, from: String? = nil, fromName: String? = nil, children: [Child]) {
        self.reason = reason
        exitCode = nil
        text = nil
        outputFile = nil
        url = nil
        value = nil
        self.from = from
        self.fromName = fromName
        endedByUser = nil
        pane = nil
        self.children = children
    }

    private enum CodingKeys: String, CodingKey {
        case reason, exitCode, text, outputFile, endedByUser, pane, url, value, from, fromName, children, timeoutCapped
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reason = try c.decode(WaitReason.self, forKey: .reason)
        exitCode = try c.decodeIfPresent(Int.self, forKey: .exitCode)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        outputFile = try c.decodeIfPresent(String.self, forKey: .outputFile)
        endedByUser = try c.decodeIfPresent(String.self, forKey: .endedByUser)
        pane = try c.decodeIfPresent(ListResult.Pane.self, forKey: .pane)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        value = c.contains(.value) ? try c.decode(JSONValue.self, forKey: .value) : nil
        from = try c.decodeIfPresent(String.self, forKey: .from)
        fromName = try c.decodeIfPresent(String.self, forKey: .fromName)
        children = try c.decodeIfPresent([Child].self, forKey: .children)
        timeoutCapped = try c.decodeIfPresent(Int.self, forKey: .timeoutCapped)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(reason, forKey: .reason)
        try c.encodeIfPresent(exitCode, forKey: .exitCode)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(outputFile, forKey: .outputFile)
        try c.encodeIfPresent(endedByUser, forKey: .endedByUser)
        try c.encodeIfPresent(pane, forKey: .pane)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(fromName, forKey: .fromName)
        try c.encodeIfPresent(children, forKey: .children)
        try c.encodeIfPresent(timeoutCapped, forKey: .timeoutCapped)
    }

    public func capped(at seconds: Int) -> WaitResult {
        var capped = self
        capped.timeoutCapped = seconds
        return capped
    }

    /// One child the wait watched. `reason` is its own news during the wait, absent when it had none.
    public struct Child: Codable, Equatable, Sendable {
        public let reason: WaitReason?
        public let exitCode: Int?
        public let text: String?
        public let outputFile: String?
        public let endedByUser: String?
        public let pane: ListResult.Pane
        /// Whether an agent closed the pane, for the short form and the exit code. The JSON leaves it out.
        public private(set) var closedByAgent = false

        public init(
            reason: WaitReason? = nil, exitCode: Int? = nil, text: String? = nil, outputFile: String? = nil,
            endedByUser: String? = nil, pane: ListResult.Pane, closedByAgent: Bool = false
        ) {
            self.reason = reason
            self.exitCode = exitCode
            self.text = text
            self.outputFile = outputFile
            self.endedByUser = endedByUser
            self.pane = pane
            self.closedByAgent = closedByAgent
        }

        private enum CodingKeys: String, CodingKey {
            case reason, exitCode, text, outputFile, endedByUser, pane
        }
    }
}

public enum WaitReason: String, Codable, Sendable {
    case stopped, exited, output, message, timeout, url, closed
    case noChildren = "no_children"
}
