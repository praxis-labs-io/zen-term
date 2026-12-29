/// `page.eval`'s answer: the page's token and the value its script returned.
public struct PageEvalResult: ControlPayload, Equatable {
    public let pane: Int
    public let value: JSONValue
    /// Whether the page animated for the whole call, nil when the request did not ask for it.
    public let animated: Bool?
    /// Why the page stopped animating before the script ended.
    public let error: String?

    public init(pane: Int, value: JSONValue, animated: Bool? = nil, error: String? = nil) {
        self.pane = pane
        self.value = value
        self.animated = animated
        self.error = error
    }
}
