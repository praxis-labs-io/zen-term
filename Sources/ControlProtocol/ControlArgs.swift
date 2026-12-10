/// A request's `args`. Each command reads the fields it takes and ignores the rest.
public struct ControlArgs: Codable, Equatable, Sendable {
    /// A workspace address: its folder as an absolute path, or its title.
    public var workspace: String?
    public var path: String?
    /// A tab address, `w<window>.t<tab>`.
    public var tab: String?
    public var cwd: String?
    public var cmd: String?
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
    public var branch: String?
    /// The commit a new branch starts from: `default` or `current`.
    public var base: String?
    public var existing: Bool?
    public var open: Bool?
    /// A keymap action's config name, like `toggle_sidebar`.
    public var name: String?
    /// The token a host login's ssh was started with, which `ssh.askpass` must carry.
    public var token: String?
    /// The question ssh asks, verbatim.
    public var prompt: String?
    /// The pid of the ssh that asks. Sent as `ssh_pid`.
    public var sshPID: Int?
    /// Seconds an `awake.on` hold lasts. Absent holds until `awake.off` or the pane exits.
    public var duration: Int?

    public init(
        workspace: String? = nil, path: String? = nil, tab: String? = nil, cwd: String? = nil, cmd: String? = nil,
        title: String? = nil, focus: Bool? = nil, force: Bool? = nil, pane: ControlAddress.Pane? = nil,
        dir: PaneDirection? = nil, text: String? = nil, enter: Bool? = nil, keys: [String]? = nil, lines: Int? = nil,
        since: PaneReadSince? = nil,
        branch: String? = nil, base: String? = nil, existing: Bool? = nil, open: Bool? = nil, name: String? = nil,
        token: String? = nil, prompt: String? = nil, sshPID: Int? = nil, duration: Int? = nil
    ) {
        self.workspace = workspace
        self.path = path
        self.tab = tab
        self.cwd = cwd
        self.cmd = cmd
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
        self.branch = branch
        self.base = base
        self.existing = existing
        self.open = open
        self.name = name
        self.token = token
        self.prompt = prompt
        self.sshPID = sshPID
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case workspace, path, tab, cwd, cmd, title, focus, force, pane, dir, text, enter, keys, lines, since, branch
        case base, existing, open, name, token, prompt, duration
        case sshPID = "ssh_pid"
    }
}
