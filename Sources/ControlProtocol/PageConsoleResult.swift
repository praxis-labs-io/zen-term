/// `page.console`'s answer: the web pane's token and its console entries, oldest first.
public struct PageConsoleResult: ControlPayload, Equatable {
    public struct Entry: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case warning, error, exception, load
        }

        public let seq: Int
        public let kind: Kind
        public let text: String
        public let source: String?

        public init(seq: Int, kind: Kind, text: String, source: String? = nil) {
            self.seq = seq
            self.kind = kind
            self.text = text
            self.source = source
        }
    }

    public let pane: Int
    public let entries: [Entry]

    public init(pane: Int, entries: [Entry]) {
        self.pane = pane
        self.entries = entries
    }
}
