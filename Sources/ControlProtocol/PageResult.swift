/// A page after a `page.*` command: its token, its address and title once the load settled with its HTTP status, why
/// the load failed, and for `page.read` its text, its links when asked for, its downloads and its sideways overflow.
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

    /// A file the page downloaded: where it saves, its state, and why it failed.
    public struct Download: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable {
            case inProgress = "in_progress"
            case done, failed
        }

        public let path: String
        public let state: State
        public let error: String?

        public init(path: String, state: State, error: String? = nil) {
            self.path = path
            self.state = state
            self.error = error
        }
    }

    /// A document wider than its viewport: both widths in CSS pixels.
    public struct Overflow: Codable, Equatable, Sendable {
        public let document: Int
        public let viewport: Int

        public init(document: Int, viewport: Int) {
            self.document = document
            self.viewport = viewport
        }
    }

    public let pane: Int
    public let url: String?
    public let title: String
    public let status: Int?
    public let error: String?
    public let text: String?
    public let links: [Link]?
    public let downloads: [Download]?
    public let overflow: Overflow?
    /// The bounds `page.open` sized the page to, as `view` gives them.
    public let bounds: ListResult.Bounds?
    /// The size the page lays out at, absent when it fills its pane.
    public let viewport: ListResult.Size?

    public init(
        pane: Int, url: String?, title: String, status: Int? = nil, error: String? = nil, text: String? = nil,
        links: [Link]? = nil,
        downloads: [Download]? = nil, overflow: Overflow? = nil, bounds: ListResult.Bounds? = nil,
        viewport: ListResult.Size? = nil
    ) {
        self.pane = pane
        self.url = url
        self.title = title
        self.status = status
        self.error = error
        self.text = text
        self.links = links
        self.downloads = downloads
        self.overflow = overflow
        self.bounds = bounds
        self.viewport = viewport
    }
}
