/// `page.eval`'s answer: the web pane's token and the value its script returned.
public struct PageEvalResult: ControlPayload, Equatable {
    public let pane: Int
    public let value: JSONValue

    public init(pane: Int, value: JSONValue) {
        self.pane = pane
        self.value = value
    }
}
