/// A web pane after a `page.*` command: its token, the page it shows once the load settled with its HTTP status, why
/// the load failed, and for `page.read` its text, its links when asked for.
public struct PageResult: ControlPayload, Equatable {
    /// A visible link: its text and the absolute URL it loads.
    public struct Link: Codable, Equatable, Sendable {
        public let text: String
        public let url: String

        public init(text: String, url: String) {
            self.text = text
            self.url = url
        }
    }

    public let pane: Int
    public let url: String?
    public let title: String
    public let status: Int?
    public let error: String?
    public let text: String?
    public let links: [Link]?
    /// The bounds `page.open` sized the page to, as `view` gives them.
    public let bounds: ListResult.Bounds?

    public init(
        pane: Int, url: String?, title: String, status: Int? = nil, error: String? = nil, text: String? = nil,
        links: [Link]? = nil, bounds: ListResult.Bounds? = nil
    ) {
        self.pane = pane
        self.url = url
        self.title = title
        self.status = status
        self.error = error
        self.text = text
        self.links = links
        self.bounds = bounds
    }
}
