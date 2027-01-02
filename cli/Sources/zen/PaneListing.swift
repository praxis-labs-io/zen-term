import ControlProtocol
import ServerKit

// A server terminal as a pane, in the shape the app lists its own.
enum PaneListing {
    struct Placement: Equatable {
        var drawer: ListResult.Drawer?
        var float = false
        var tabNamed = false
    }

    static func pane(
        of terminal: ServerTerminal, startedOn core: String?, parent: ServerTerminal? = nil, awayParent: String? = nil,
        placement: Placement = Placement()
    ) -> ListResult.Pane {
        let cwd = terminal.foreground.flatMap { $0.cwd.isEmpty ? nil : $0.cwd } ?? terminal.cwd
        let liveParent = parent?.isLive == true ? parent : nil
        return ListResult.Pane(
            token: token(of: terminal, startedOn: core), address: terminal.address, drawer: placement.drawer,
            float: placement.float ? true : nil, title: terminal.title ?? "", cwd: cwd, busy: terminal.isBusy,
            process: terminal.isLive ? terminal.foreground.flatMap(process) : nil,
            agent: terminal.isLive ? terminal.status.map(agent) : nil,
            name: terminal.labels[ServerLabel.name] ?? terminal.name,
            parent: liveParent.flatMap { token(of: $0, startedOn: core) },
            parentAddress: liveParent.map(\.address) ?? awayParent, tabNamed: placement.tabNamed ? true : nil)
    }

    // A terminal another machine holds, or another Mac's app started here, carries the token that app minted, which
    // no pane here answers to. A terminal with no starter label predates it and keeps its token.
    static func token(of terminal: ServerTerminal, startedOn core: String?) -> Int? {
        guard TerminalAddress.machine(of: terminal.address) == nil,
            terminal.labels[ServerLabel.startedBy].map({ $0 == core }) ?? true
        else { return nil }
        return terminal.labels[ServerLabel.pane].flatMap(Int.init)
    }

    static func auxiliaryToken(of shown: ListResult.Pane, serving terminal: ServerTerminal, core: String?) -> Int? {
        guard shown.drawer != nil || terminal.labels[ServerLabel.tool] == ServerLabel.scratchTool,
            terminal.labels[ServerLabel.startedBy].map({ $0 == core }) ?? true
        else { return nil }
        return shown.token
    }

    private static func process(_ foreground: TerminalForeground) -> ListResult.Process? {
        ListResult.Process.named(pid: foreground.pid, name: foreground.name, argv: foreground.argv)
    }

    private static func agent(_ report: ServerProgramStatus.Report) -> ListResult.Agent {
        let status = ListResult.AgentStatus(rawValue: report.state)
        let state: ListResult.AgentState =
            switch status {
            case .working?: .working
            case .blocked?, .done?: .waiting
            case .idle?, .error?, nil: .idle
            }
        return ListResult.Agent(
            name: report.app.isEmpty ? nil : AgentKey.listed(report.app), state: state, status: status,
            kind: status == .blocked ? report.kind.flatMap(ListResult.AgentNeed.init(rawValue:)) : nil,
            msg: report.message, title: report.title)
    }
}
