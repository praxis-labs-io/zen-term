/// A request's `args`. Each command reads the fields it takes and ignores the rest.
public struct ControlArgs: Codable, Equatable, Sendable {
    /// A workspace address: its folder as an absolute path, or its title.
    public var workspace: String?
    public var path: String?
    /// A tab address, `w<window>.t<tab>`.
    public var tab: String?
    public var title: String?
    public var focus: Bool?
    public var force: Bool?
    public var pane: ControlAddress.Pane?
    public var dir: PaneDirection?
    public var text: String?
    public var enter: Bool?
    /// `PaneKey` names, pressed in order.
    public var keys: [String]?
    public var lines: Int?
    public var since: PaneReadSince?
    /// A keymap action's config name, like `toggle_sidebar`.
    public var name: String?
    /// The token a host login's ssh was started with, which `ssh.askpass` must carry.
    public var token: String?
    /// The question ssh asks, verbatim.
    public var prompt: String?
    /// The pid of the ssh that asks. Sent as `ssh_pid`.
    public var sshPID: Int?
    /// Answer as the command would, and change nothing. Sent as `dry_run`.
    public var dryRun: Bool?
    /// What a page loads: a URL, a file, a host or a search, as `page.open` and `page.navigate` read it.
    public var address: String?
    /// A history move for `page.navigate`.
    public var navigation: PageNavigation?
    /// `page.open` opens the page in a new tab, else beside its pane.
    public var newTab: Bool?
    /// `page.read` also answers the page's visible links.
    public var links: Bool?
    /// `page.open` and `page.navigate` answer once the page's visible text contains it. Sent as `wait_for`.
    public var waitFor: String?
    /// The body of the async function `page.eval` runs in the page.
    public var script: String?
    /// `page.eval` runs the page's animations while the script runs, though nothing shows it.
    public var animate: Bool?
    /// `page.console` answers only the entries past this sequence number.
    public var after: Int?
    /// How wide `pane.resize` makes a pane, or `page.open` the page it splits off.
    public var width: PaneExtent?
    /// How tall `pane.resize` makes a pane, or `page.open` the page it splits off.
    public var height: PaneExtent?
    /// `page.open` opens the page in a float over the caller's tab, for a person to act on. `pane.move` moves the pane to
    /// a float of the agent that started it.
    public var float: Bool?
    /// `page.wait` answers once the page goes to a URL that contains it, or waits for a message when nil.
    public var url: String?
    /// Match the full URL path instead of searching the whole URL.
    public var exactPath: Bool?
    /// The seconds `page.wait` holds before it answers `timeout`.
    public var timeout: Int?
    /// The drawer `pane.drawer` starts or reuses.
    public var edge: ListResult.Drawer?
    /// `page.open` opens the page in this drawer of the caller's tab. With `force`, it ends what the drawer runs.
    public var drawer: ListResult.Drawer?
    public var cwd: String?
    public var command: String?
    /// How many places `workspace.move` moves the workspace down its machine's section, up when negative, or
    /// `tab.move` moves the tab right in its tab bar, left when negative.
    public var step: Int?
    /// The way `pane.move` moves the pane.
    public var toward: PaneSide?
    /// What `pane.arrange` does.
    public var arrangement: PaneArrangement?
    /// `pane.move` moves the pane into Scratch, of its own tab or of the one `tab` names. `page.open` opens the page in
    /// Scratch of the caller's tab, hidden without `focus`. With `force`, it ends what Scratch runs.
    public var scratch: Bool?
    /// `pane.move` splits this pane, on the side `side` names.
    public var beside: ControlAddress.Pane?
    /// The side of `beside` the pane takes.
    public var side: PaneSide?
    /// `pane.move` puts the pane on the divider between these two neighbors.
    public var between: [ControlAddress.Pane]?
    /// `pane.move` puts the pane at this edge of the layout, at full height or width. Sent as `layout_edge`.
    public var layoutEdge: PaneSide?
    /// `pane.move` trades this pane's place with another tiled pane of its tab.
    public var swap: ControlAddress.Pane?
    /// `page.open` keeps the page open after its parent closes. Sent as `outlive_parent`.
    public var outliveParent: Bool?
    /// The size `page.open` or `page.resize` lays the page out at, whatever its pane's.
    public var viewport: PageViewport?
    /// `pane.snapshot` captures only the first element this CSS selector matches on a page.
    public var selector: String?

    public init(
        workspace: String? = nil, path: String? = nil, tab: String? = nil, title: String? = nil, focus: Bool? = nil,
        force: Bool? = nil, pane: ControlAddress.Pane? = nil,
        dir: PaneDirection? = nil, text: String? = nil, enter: Bool? = nil, keys: [String]? = nil, lines: Int? = nil,
        since: PaneReadSince? = nil,
        name: String? = nil,
        token: String? = nil, prompt: String? = nil, sshPID: Int? = nil, dryRun: Bool? = nil, address: String? = nil,
        navigation: PageNavigation? = nil, newTab: Bool? = nil, links: Bool? = nil,
        waitFor: String? = nil, script: String? = nil, after: Int? = nil, width: PaneExtent? = nil,
        height: PaneExtent? = nil, float: Bool? = nil, url: String? = nil, exactPath: Bool? = nil, timeout: Int? = nil,
        edge: ListResult.Drawer? = nil, drawer: ListResult.Drawer? = nil, cwd: String? = nil, command: String? = nil,
        outliveParent: Bool? = nil, step: Int? = nil, toward: PaneSide? = nil, arrangement: PaneArrangement? = nil,
        scratch: Bool? = nil, beside: ControlAddress.Pane? = nil, side: PaneSide? = nil,
        between: [ControlAddress.Pane]? = nil, layoutEdge: PaneSide? = nil, swap: ControlAddress.Pane? = nil,
        viewport: PageViewport? = nil, selector: String? = nil, animate: Bool? = nil
    ) {
        self.workspace = workspace
        self.path = path
        self.tab = tab
        self.title = title
        self.focus = focus
        self.force = force
        self.pane = pane
        self.dir = dir
        self.text = text
        self.enter = enter
        self.keys = keys
        self.lines = lines
        self.since = since
        self.name = name
        self.token = token
        self.prompt = prompt
        self.sshPID = sshPID
        self.dryRun = dryRun
        self.address = address
        self.navigation = navigation
        self.newTab = newTab
        self.links = links
        self.waitFor = waitFor
        self.script = script
        self.after = after
        self.width = width
        self.height = height
        self.float = float
        self.url = url
        self.exactPath = exactPath
        self.timeout = timeout
        self.edge = edge
        self.drawer = drawer
        self.cwd = cwd
        self.command = command
        self.outliveParent = outliveParent
        self.step = step
        self.toward = toward
        self.arrangement = arrangement
        self.scratch = scratch
        self.beside = beside
        self.side = side
        self.between = between
        self.layoutEdge = layoutEdge
        self.swap = swap
        self.viewport = viewport
        self.selector = selector
        self.animate = animate
    }

    private enum CodingKeys: String, CodingKey {
        case workspace, path, tab, title, focus, force, pane, dir, text, enter, keys, lines, since
        case name, token, prompt
        case sshPID = "ssh_pid"
        case dryRun = "dry_run"
        case address, navigation, width, height
        case newTab = "new_tab"
        case links
        case waitFor = "wait_for"
        case exactPath = "exact_path"
        case script, animate, after, float, url, timeout, edge, drawer, cwd, command, step
        case toward, arrangement, scratch
        case beside, side, between, swap, viewport, selector
        case layoutEdge = "layout_edge"
        case outliveParent = "outlive_parent"
    }
}
