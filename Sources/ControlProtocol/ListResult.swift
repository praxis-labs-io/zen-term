internal import ZenTermCore

/// Every window, its workspaces in sidebar order, their tabs in tab order, and each tab's panes, then drawers, then float panes.
/// With no app, one window with no `id` or `key` holds every machine's workspaces, and no workspace or tab is `active`.
public struct ListResult: ControlPayload, Equatable {
    public let windows: [Window]

    public init(windows: [Window]) { self.windows = windows }

    public struct Window: Codable, Equatable, Sendable {
        public let id: String?
        public let key: Bool?
        public let workspaces: [Workspace]

        public init(id: String?, key: Bool?, workspaces: [Workspace]) {
            self.id = id
            self.key = key
            self.workspaces = workspaces
        }
    }

    /// `machine` names the added machine a workspace runs on, and its `folder` is a path there; it is absent on this
    /// Mac.
    public struct Workspace: Codable, Equatable, Sendable {
        public let title: String
        public let folder: String
        public let machine: String?
        public let configured: Bool
        public let worktree: Worktree?
        public let active: Bool?
        public let tabs: [Tab]

        public init(
            title: String, folder: String, machine: String? = nil, configured: Bool,
            worktree: Worktree?, active: Bool?, tabs: [Tab]
        ) {
            self.title = title
            self.folder = folder
            self.machine = machine
            self.configured = configured
            self.worktree = worktree
            self.active = active
            self.tabs = tabs
        }
    }

    /// The worktree a workspace was opened from: its name and the folder of the workspace it belongs to.
    public struct Worktree: Codable, Equatable, Sendable {
        public let name: String
        public let parent: String

        public init(name: String, parent: String) {
            self.name = name
            self.parent = parent
        }
    }

    /// `id` is the tab's `w1.t3` address, or with no app its key. `size` is its canvas in points, absent with no app.
    public struct Tab: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let active: Bool?
        public let panes: [Pane]
        public let size: Size?

        public init(id: String, title: String, active: Bool?, panes: [Pane], size: Size? = nil) {
            self.id = id
            self.title = title
            self.active = active
            self.panes = panes
            self.size = size
        }
    }

    /// A width and height in points.
    public struct Size: Codable, Equatable, Sendable {
        public let width: Double
        public let height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    /// A frame in points, origin top left.
    public struct Bounds: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// What a pane's `bounds` are measured in when it is not its tab's canvas.
    public enum BoundsSpace: String, Codable, Sendable {
        case window
    }

    /// One pane or drawer, as `zen list` and `pane.get` report it. `token` is its `$ZEN_PANE` number, absent for a terminal
    /// with no `zen.pane` label. `address` is its terminal's (`t7`, `air/t7`), absent for a pane with no terminal.
    /// `drawer` is set for a drawer, `float` for a float pane, and `tabNamed` when its tab carries a name someone gave
    /// it. `process` is absent when the program cannot be read. `name`, `parent` (the live pane that ran it, by token
    /// and by `parentAddress`) are set by `pane.run`, and `firstTask` by its answer, or while its task was not sent in time. `bounds` is its frame in its tab's canvas, or in
    /// the window when `boundsIn` says so, absent when nothing draws it. `canvas` is its tab's canvas, and `lastTyped` the
    /// machine a person last typed into it from, both set by `pane get`.
    /// `viewport` is the size a page lays out at, absent for a page that fills its pane.
    public struct Pane: ControlPayload, Equatable {
        public let token: Int?
        public let address: String?
        public let drawer: Drawer?
        public let float: Bool?
        public let title: String
        public let cwd: String?
        public let busy: Bool
        public let process: Process?
        public let agent: Agent?
        public let name: String?
        public let parent: Int?
        public let parentAddress: String?
        public let firstTask: FirstTask?
        public let tabNamed: Bool?
        /// `page` for a page, absent for a terminal.
        public let kind: String?
        /// The URL the page shows.
        public let url: String?
        /// The path of the file or folder the page shows, on its tab's machine, absent for a page that shows a site.
        public let file: String?
        public let bounds: Bounds?
        public let boundsIn: BoundsSpace?
        public let canvas: Size?
        public let viewport: Size?
        public let lastTyped: LastTyped?

        public init(
            token: Int?, address: String? = nil, drawer: Drawer?, float: Bool? = nil, title: String, cwd: String?,
            busy: Bool, process: Process? = nil, agent: Agent?, name: String? = nil, parent: Int? = nil,
            parentAddress: String? = nil, firstTask: FirstTask? = nil, tabNamed: Bool? = nil, kind: String? = nil,
            url: String? = nil, file: String? = nil, bounds: Bounds? = nil, boundsIn: BoundsSpace? = nil,
            canvas: Size? = nil, viewport: Size? = nil, lastTyped: LastTyped? = nil
        ) {
            self.token = token
            self.address = address
            self.drawer = drawer
            self.float = float
            self.title = title
            self.cwd = cwd
            self.busy = busy
            self.process = process
            self.agent = agent
            self.name = name
            self.parent = parent
            self.parentAddress = parentAddress
            self.firstTask = firstTask
            self.tabNamed = tabNamed
            self.kind = kind
            self.url = url
            self.file = file
            self.bounds = bounds
            self.boundsIn = boundsIn
            self.canvas = canvas
            self.viewport = viewport
            self.lastTyped = lastTyped
        }

        /// The terminal address zen uses to name this pane, or its token when it has no address.
        public var argument: String { address ?? token.map(String.init) ?? "" }

        /// The pane with the facts its terminal answers in place of its own.
        public func overlaying(token: Int?, process: Process?, name: String?, parent: Int?, parentAddress: String?)
            -> Pane
        {
            Pane(
                token: token, address: address, drawer: drawer, float: float, title: title, cwd: cwd, busy: busy,
                process: process, agent: agent, name: name, parent: parent, parentAddress: parentAddress,
                firstTask: firstTask, tabNamed: tabNamed, kind: kind, url: url, file: file, bounds: bounds,
                boundsIn: boundsIn, canvas: canvas, viewport: viewport, lastTyped: lastTyped)
        }

        /// The pane with `firstTask` in place of its own.
        public func carrying(firstTask: FirstTask?) -> Pane {
            Pane(
                token: token, address: address, drawer: drawer, float: float, title: title, cwd: cwd, busy: busy,
                process: process, agent: agent, name: name, parent: parent, parentAddress: parentAddress,
                firstTask: firstTask, tabNamed: tabNamed, kind: kind, url: url, file: file, bounds: bounds,
                boundsIn: boundsIn, canvas: canvas, viewport: viewport, lastTyped: lastTyped)
        }

        /// The pane drawn at `bounds`, measured in `boundsIn`, in place of its own.
        public func placing(bounds: Bounds?, boundsIn: BoundsSpace?) -> Pane {
            Pane(
                token: token, address: address, drawer: drawer, float: float, title: title, cwd: cwd, busy: busy,
                process: process, agent: agent, name: name, parent: parent, parentAddress: parentAddress,
                firstTask: firstTask, tabNamed: tabNamed, kind: kind, url: url, file: file, bounds: bounds,
                boundsIn: boundsIn, canvas: canvas, viewport: viewport, lastTyped: lastTyped)
        }

        /// The pane with `lastTyped` in place of its own.
        public func carrying(lastTyped: LastTyped?) -> Pane {
            Pane(
                token: token, address: address, drawer: drawer, float: float, title: title, cwd: cwd, busy: busy,
                process: process, agent: agent, name: name, parent: parent, parentAddress: parentAddress,
                firstTask: firstTask, tabNamed: tabNamed, kind: kind, url: url, file: file, bounds: bounds,
                boundsIn: boundsIn, canvas: canvas, viewport: viewport, lastTyped: lastTyped)
        }

        /// The pane with its tab's `canvas` in place of its own.
        public func carrying(canvas: Size?) -> Pane {
            Pane(
                token: token, address: address, drawer: drawer, float: float, title: title, cwd: cwd, busy: busy,
                process: process, agent: agent, name: name, parent: parent, parentAddress: parentAddress,
                firstTask: firstTask, tabNamed: tabNamed, kind: kind, url: url, file: file, bounds: bounds,
                boundsIn: boundsIn, canvas: canvas, viewport: viewport, lastTyped: lastTyped)
        }

        private enum CodingKeys: String, CodingKey {
            case token, address, drawer, float, title, cwd, busy, process, agent, name, parent, kind, url, file
            case bounds, canvas, viewport
            case boundsIn = "bounds_in"
            case parentAddress = "parent_address"
            case firstTask = "first_task"
            case tabNamed = "tab_named"
            case lastTyped = "last_typed"
        }
    }

    /// The pane's foreground program: its process group's leader and that process's name.
    public struct Process: Codable, Equatable, Sendable {
        public let pid: Int32
        public let program: String

        public init(pid: Int32, program: String) {
            self.pid = pid
            self.program = program
        }

        /// The foreground process `pid`, named for its argv[0], else its OS name `name`. Nil when both are empty.
        public static func named(pid: Int32, name: String, argv: [String]) -> Process? {
            let program = argv.first.flatMap(programName(argument:)) ?? name
            return program.isEmpty ? nil : Process(pid: pid, program: program)
        }
    }

    public enum Drawer: String, Codable, Sendable {
        case bottom, right
    }

    /// `state` is the app's reading; `status`, `kind`, `msg` and `title` are the agent's own last OSC 7501 report,
    /// absent when it sent none.
    public struct Agent: Codable, Equatable, Sendable {
        public let name: String?
        public let state: AgentState
        public let status: AgentStatus?
        public let kind: AgentNeed?
        public let msg: String?
        public let title: String?

        public init(
            name: String?, state: AgentState, status: AgentStatus? = nil, kind: AgentNeed? = nil, msg: String? = nil,
            title: String? = nil
        ) {
            self.name = name
            self.state = state
            self.status = status
            self.kind = kind
            self.msg = msg
            self.title = title
        }
    }

    public enum AgentState: String, Codable, Sendable {
        case working, waiting, idle
    }

    /// The OSC 7501 state word, as the program sent it.
    public enum AgentStatus: String, Codable, Sendable {
        case idle, working, done, blocked, error
    }

    /// What a `blocked` agent is waiting on, as the program sent it.
    public enum AgentNeed: String, Codable, Sendable {
        case permission, question, auth
    }
}
