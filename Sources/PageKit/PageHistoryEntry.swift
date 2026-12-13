import AppKit

/// One entry of a page's back and forward list. `offset` counts from the page showing: 0 is it, below 0 is back.
public struct PageHistoryEntry: Sendable, Equatable {
    public let id: UUID
    public let offset: Int
    public let url: URL
    public let title: String
    /// The file the entry shows when it was served from a folder or loaded as a file URL, else nil.
    public let file: URL?
    public let contentType: String?
    public let favicon: NSImage?

    public init(
        id: UUID = UUID(), offset: Int, url: URL, title: String, file: URL? = nil,
        contentType: String? = nil, favicon: NSImage? = nil
    ) {
        self.id = id
        self.offset = offset
        self.url = url
        self.title = title
        self.file = file
        self.contentType = contentType
        self.favicon = favicon
    }
}
