/// Why `pane.wait` answered, with `pane` as `pane.get` reports it or the caller's `children`. On `exited`, when known:
/// `exitCode`, the last lines as `text`, `outputFile`, the path of a `zen pane run` pane's saved output, and
/// `endedByUser`, `quit` or `close` when a person ended the program. `timeoutCapped` is the seconds waited when the
/// asked timeout was longer. `page.wait` answers `url` with the `url` the web pane went to, or `closed` when it closed
/// first.
public struct WaitResult: ControlPayload, Equatable {
    public let reason: WaitReason
    public let exitCode: Int?
    public let text: String?
    public let outputFile: String?
    public let endedByUser: String?
    public let pane: ListResult.Pane?
    /// The URL a web pane went to, for `url`.
    public let url: String?
    public let children: [Child]?
    public private(set) var timeoutCapped: Int?

    public init(
        reason: WaitReason, exitCode: Int? = nil, text: String? = nil, outputFile: String? = nil,
        endedByUser: String? = nil, url: String? = nil, pane: ListResult.Pane
    ) {
        self.reason = reason
        self.exitCode = exitCode
        self.text = text
        self.outputFile = outputFile
        self.url = url
        self.endedByUser = endedByUser
        self.pane = pane
        children = nil
    }

    public init(reason: WaitReason, children: [Child]) {
        self.reason = reason
        exitCode = nil
        text = nil
        outputFile = nil
        url = nil
        endedByUser = nil
        pane = nil
        self.children = children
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

        public init(
            reason: WaitReason? = nil, exitCode: Int? = nil, text: String? = nil, outputFile: String? = nil,
            endedByUser: String? = nil, pane: ListResult.Pane
        ) {
            self.reason = reason
            self.exitCode = exitCode
            self.text = text
            self.outputFile = outputFile
            self.endedByUser = endedByUser
            self.pane = pane
        }
    }
}

public enum WaitReason: String, Codable, Sendable {
    case stopped, exited, output, message, timeout, url, closed
    case noChildren = "no_children"
}
