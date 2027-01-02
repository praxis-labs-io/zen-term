import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import WorktreeKit
import ZenTermCore

// What the menu bar menu lists: agents by what they need, and the workspaces still running.
struct MenuBarContents: Equatable {
    enum Group: CaseIterable {
        case waiting, working, done

        var heading: String { tone.accessibilityName }

        var dot: StateDot.State {
            switch self {
            case .waiting: return .blocked
            case .working: return .working
            case .done: return .done
            }
        }

        private var tone: AttentionTone {
            switch self {
            case .waiting: return .blocked
            case .working: return .working
            case .done: return .done
            }
        }

        // As the sidebar reads them: a failed agent waits like an asking one, and a turn no one saw end is Done.
        init?(_ record: TerminalStatusRecord, turnSeen: UInt64?) {
            switch record.status?.state {
            case .blocked, .failed: self = .waiting
            case .working: self = .working
            case .done: self = .done
            case .idle where record.turn > (turnSeen ?? 0): self = .done
            case .idle, nil: return nil
            }
        }
    }

    struct Report: Equatable {
        let address: String
        let status: TerminalProgramStatus
        let group: Group
        let since: Date
    }

    struct Agent: Equatable {
        let address: String
        let name: String
        let group: Group
        let detail: String
        // Nothing places another machine's unlaid terminal in a window, so its row has no pane to land on.
        var lands = true
    }

    struct Workspace: Equatable {
        let title: String
        let tabs: Int
        let pane: Int?
    }

    let agents: [Agent]
    let workspaces: [Workspace]
    let isRunning: Bool

    static let nothingRunning = MenuBarContents(agents: [], workspaces: [], isRunning: false)

    private init(agents: [Agent], workspaces: [Workspace], isRunning: Bool) {
        self.agents = agents
        self.workspaces = workspaces
        self.isRunning = isRunning
    }

    // The server lists no terminal of an offline machine, so its agents are placed by the layout and marked offline.
    init(
        layout: [LayoutDocument.Workspace], live: [LiveTerminal], reports: [Report],
        machines: [TerminalKit.Machine] = []
    ) {
        let offline = Dictionary(machines.filter(\.state.isOffline).map { ($0.name, $0.state) }) { first, _ in first }
        let here = live.filter(\.isOnThisMachine)
        let byWorkspace = Dictionary(grouping: here) { $0.labels[ServerLabel.workspace] ?? "" }
        let titles = Dictionary(layout.map { ($0.key.uuidString, Self.title(of: $0)) }) { first, _ in first }
        let liveByAddress = Dictionary(live.map { ($0.address, $0) }) { first, _ in first }
        workspaces = layout.compactMap { workspace in
            guard let terminals = byWorkspace[workspace.key.uuidString], !terminals.isEmpty else { return nil }
            return Workspace(
                title: Self.title(of: workspace), tabs: Set(terminals.compactMap { $0.labels[ServerLabel.tab] }).count,
                pane: terminals.lazy.compactMap { Self.pane($0) }.first)
        }
        let laidOut = Dictionary(
            layout.flatMap { workspace in
                workspace.tabs.flatMap(\.terminals).compactMap { $0.terminal.map { ($0, Self.title(of: workspace)) } }
            }
        ) { first, _ in first }
        agents = reports.compactMap { report -> (Agent, Date)? in
            let machine = TerminalAddress.machine(of: report.address)
            let offState = machine.flatMap { offline[$0] }
            let place: String
            if let terminal = liveByAddress[report.address] {
                place =
                    terminal.labels[ServerLabel.workspace].flatMap { titles[$0] }
                    ?? workspaceName(
                        facts: WorkspaceFacts(pinned: nil, given: nil, paneFolder: nil, folder: terminal.cwd),
                        home: HomeFolder.path)
            } else if let machine, offState != nil {
                place = laidOut[report.address] ?? machine
            } else {
                return nil
            }
            let hasParent = liveByAddress[report.address]?.labels[ServerLabel.parent] != nil
            let isDone = AgentStateEngine.shown(report.status, hasParent: hasParent) == .done
            let group = isDone ? .done : report.group
            let detail =
                offState.map { "\(place) · \($0.word)" }
                ?? (group == .waiting ? "\(place) · \(AgentAsk.message(report.status))" : place)
            let agent = Agent(
                address: report.address,
                name: report.status.app.map(AgentKey.listed)
                    ?? AgentRoster.unnamed,
                group: group, detail: detail, lands: machine == nil || laidOut[report.address] != nil)
            return (agent, report.since)
        }
        .sorted { lhs, rhs in
            let left = Group.allCases.firstIndex(of: lhs.0.group) ?? 0
            let right = Group.allCases.firstIndex(of: rhs.0.group) ?? 0
            if left != right { return left < right }
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.address < rhs.0.address
        }
        .map(\.0)
        isRunning = !here.isEmpty
    }

    private static func pane(_ terminal: LiveTerminal) -> Int? {
        terminal.labels[ServerLabel.pane].flatMap(Int.init)
    }

    // The sidebar's name for a workspace, short of an unnamed one's active tab folder, which the layout does not hold.
    private static func title(of workspace: LayoutDocument.Workspace) -> String {
        workspaceName(
            facts: WorkspaceFacts(
                pinned: workspace.pinnedName, given: workspace.name, paneFolder: nil, folder: workspace.folder),
            home: HomeFolder.path)
    }
}
