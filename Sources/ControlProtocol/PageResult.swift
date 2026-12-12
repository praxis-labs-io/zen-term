/// A web pane after a `page.*` command: its token, the page it shows once the load settled, why the load failed, and
/// for `page.read` its text.
public struct PageResult: ControlPayload, Equatable {
    public let pane: Int
    public let url: String?
    public let title: String
    public let error: String?
    public let text: String?

    public init(pane: Int, url: String?, title: String, error: String? = nil, text: String? = nil) {
        self.pane = pane
        self.url = url
        self.title = title
        self.error = error
        self.text = text
    }
}
