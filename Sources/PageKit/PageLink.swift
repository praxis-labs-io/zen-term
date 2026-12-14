/// A visible link on a page: its text and the absolute URL it loads.
public struct PageLink: Sendable, Equatable {
    public let text: String
    public let url: String

    public init(text: String, url: String) {
        self.text = text
        self.url = url
    }
}
