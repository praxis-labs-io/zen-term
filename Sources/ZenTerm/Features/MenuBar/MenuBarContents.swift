import Foundation
import TerminalKit

// What the menu bar menu lists while no window is open: agents by what they need, and the workspaces still running.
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

        // An agent that failed has stopped and needs you as much as one asking, as the sidebar reads it. A turn that
        // ended since the last window closed went unseen, which is what the sidebar's Done means.
        init?(_ record: TerminalStatusRecord, turnAtClose: UInt64?) {
            switch record.status?.state {
            case .blocked, .failed: self = .waiting
            case .working: self = .working
            case .done: self = .done
            case .idle where record.turn > (turnAtClose ?? 0): self = .done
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
        let pane: Int?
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

    init(layout: [LayoutDocument.Workspace], live: [LiveTerminal], reports: [Report]) {
        let byWorkspace = Dictionary(grouping: live) { $0.labels[ServerLabel.workspace] ?? "" }
        let titles = Dictionary(layout.map { ($0.key.uuidString, Self.title(of: $0)) }) { first, _ in first }
        let liveByAddress = Dictionary(live.map { ($0.address, $0) }) { first, _ in first }
        workspaces = layout.compactMap { workspace in
            guard let terminals = byWorkspace[workspace.key.uuidString], !terminals.isEmpty else { return nil }
            return Workspace(
                title: Self.title(of: workspace), tabs: Set(terminals.compactMap { $0.labels[ServerLabel.tab] }).count,
                pane: terminals.lazy.compactMap(Self.pane).first)
        }
        agents = reports.compactMap { report -> (Agent, Date)? in
            guard let terminal = liveByAddress[report.address] else { return nil }
            let group = report.group
            let place =
                terminal.labels[ServerLabel.workspace].flatMap { titles[$0] }
                ?? PathDisplay.folderName(URL(fileURLWithPath: terminal.cwd)) ?? terminal.cwd
            let agent = Agent(
                address: report.address,
                name: report.status.app.map { AgentRules.key(for: $0) ?? $0 }
                    ?? AgentRoster.unnamed,
                group: group, detail: group == .waiting ? "\(place) · \(AgentAsk.message(report.status))" : place,
                pane: Self.pane(terminal))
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
        isRunning = !live.isEmpty
    }

    private static func pane(_ terminal: LiveTerminal) -> Int? {
        terminal.labels[ServerLabel.pane].flatMap(Int.init)
    }

    // The sidebar's name for a workspace, short of an unnamed one's active tab folder, which the layout does not hold.
    private static func title(of workspace: LayoutDocument.Workspace) -> String {
        let folder = URL(fileURLWithPath: workspace.folder)
        return workspace.pinnedName ?? workspace.name ?? PathDisplay.folderName(folder) ?? folder.path
    }
}
