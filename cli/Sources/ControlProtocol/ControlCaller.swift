/// Who sent a request: `pane` is the client's `$ZEN_PANE` when it runs in one, and `cwd` the client's own folder.
/// `terminal` is a server terminal's address, set by ZenTerm Server when it relays a request from a terminal on
/// another machine: the pane showing it is the caller, and it reaches only that pane's own pages.
public struct ControlCaller: Codable, Equatable, Sendable {
    public let pane: Int?
    public let cwd: String?
    public let terminal: String?

    public init(pane: Int?) { self.init(pane: pane, cwd: nil) }

    public init(pane: Int?, cwd: String?, terminal: String? = nil) {
        self.pane = pane
        self.cwd = cwd
        self.terminal = terminal
    }
}
