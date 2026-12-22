/// The workspace a tab is in after `tab.move`, and its tabs, leftmost first.
public struct TabMoveResult: ControlPayload, Equatable {
    public struct Entry: Codable, Equatable, Sendable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public let window: String
    public let workspace: String
    public let folder: String
    public let tabs: [Entry]

    public init(window: String, workspace: String, folder: String, tabs: [Entry]) {
        self.window = window
        self.workspace = workspace
        self.folder = folder
        self.tabs = tabs
    }
}
