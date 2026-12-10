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
        of terminal: ServerTerminal, parent: ServerTerminal? = nil, placement: Placement = Placement()
    ) -> ListResult.Pane {
        let cwd = terminal.foreground.flatMap { $0.cwd.isEmpty ? nil : $0.cwd } ?? terminal.cwd
        let liveParent = parent?.isLive == true ? parent : nil
        return ListResult.Pane(
            token: token(of: terminal), address: terminal.address, drawer: placement.drawer,
            float: placement.float ? true : nil, title: terminal.title ?? "", cwd: cwd, busy: terminal.isBusy,
            process: terminal.isLive ? terminal.foreground.flatMap(process) : nil,
            agent: terminal.isLive ? terminal.status.map(agent) : nil,
            name: terminal.labels[ServerLabel.name] ?? terminal.name, parent: liveParent.flatMap(token(of:)),
            parentAddress: liveParent.map(\.address), tabNamed: placement.tabNamed ? true : nil)
    }

    // Another machine's terminal carries the token its own app minted, which no pane here answers to.
    static func token(of terminal: ServerTerminal) -> Int? {
        guard TerminalAddress.machine(of: terminal.address) == nil else { return nil }
        return terminal.labels[ServerLabel.pane].flatMap(Int.init)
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
