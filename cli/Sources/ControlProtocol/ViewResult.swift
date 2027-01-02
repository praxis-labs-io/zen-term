import Foundation

/// What the app shows: windows, their workspaces in sidebar order, tabs and panes, each workspace and tab by key, and the
/// server its terminal addresses belong to. `server` is absent from a reply to an older request shape.
public struct ViewResult: ControlPayload, Equatable {
    public let windows: [Window]
    public let server: Server?

    public init(windows: [Window], server: Server? = nil) {
        self.windows = windows
        self.server = server
    }

    /// The app's ZenTerm Server: the executable that reaches it and its session, nil for the default one.
    public struct Server: Codable, Equatable, Sendable {
        public let executable: String
        public let session: String?

        public init(executable: String, session: String?) {
            self.executable = executable
            self.session = session
        }
    }

    public struct Window: Codable, Equatable, Sendable {
        public let id: String
        public let key: Bool
        public let workspaces: [Workspace]

        public init(id: String, key: Bool, workspaces: [Workspace]) {
            self.id = id
            self.key = key
            self.workspaces = workspaces
        }
    }

    /// `machine`, `folder`, `configured` and `worktree` as `zen list` prints them.
    public struct Workspace: Codable, Equatable, Sendable {
        public let key: UUID
        public let title: String
        public let folder: String
        public let machine: String?
        public let configured: Bool
        public let worktree: ListResult.Worktree?
        public let active: Bool
        public let tabs: [Tab]

        public init(
            key: UUID, title: String, folder: String, machine: String?, configured: Bool,
            worktree: ListResult.Worktree?, active: Bool, tabs: [Tab]
        ) {
            self.key = key
            self.title = title
            self.folder = folder
            self.machine = machine
            self.configured = configured
            self.worktree = worktree
            self.active = active
            self.tabs = tabs
        }
    }

    /// `id` is the tab's `w1.t3` address. `size` is its canvas in points.
    public struct Tab: Codable, Equatable, Sendable {
        public let key: UUID
        public let id: String
        public let title: String
        public let active: Bool
        public let panes: [ListResult.Pane]
        /// The variables its workspace's config gives a pane it opens, nil when it gives none.
        public let environment: [String: String]?
        public let size: ListResult.Size?

        public init(
            key: UUID, id: String, title: String, active: Bool, panes: [ListResult.Pane],
            environment: [String: String]? = nil, size: ListResult.Size? = nil
        ) {
            self.key = key
            self.id = id
            self.title = title
            self.active = active
            self.panes = panes
            self.environment = environment
            self.size = size
        }
    }

    /// The one pane a `view` of a single pane answers, nil when it holds none.
    public var pane: ListResult.Pane? { panes.first }

    /// The pane whose terminal is at `address`, nil when no window shows it.
    public func pane(address: String) -> ListResult.Pane? { panes.first { $0.address == address } }

    /// The pane the app numbers `token`, nil when no window shows it.
    public func pane(token: Int) -> ListResult.Pane? { panes.first { $0.token == token } }

    /// The tab holding `pane`, found by its address, else its token; nil when no window shows it.
    public func tab(holding pane: ListResult.Pane) -> Tab? {
        tabs.first { tab in
            tab.panes.contains { shown in
                pane.address.map { shown.address == $0 } ?? (pane.token != nil && shown.token == pane.token)
            }
        }
    }

    private var tabs: [Tab] { windows.flatMap { $0.workspaces.flatMap(\.tabs) } }

    private var panes: [ListResult.Pane] {
        windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } }
    }
}
