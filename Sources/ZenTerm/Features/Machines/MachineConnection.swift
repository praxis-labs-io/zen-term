import TerminalKit

// What the Edit Machine form's Connection box shows: the machine's state word, the one action that state needs,
// and a line that always says something.
struct MachineConnection: Equatable {
    enum Action: Equatable {
        case reconnect, logIn, update

        var title: String {
            switch self {
            case .reconnect: "Reconnect"
            case .logIn: "Log In"
            case .update: "Update"
            }
        }
    }

    enum Activity: Equatable {
        case resting
        case working(String, holdsForm: Bool)
        case succeeded(String)
        case failed(String)
    }

    var word: String
    var address: String
    var action: Action
    var actionEnabled: Bool
    var line: String
    var lineIsError: Bool
    var isWorking: Bool
    var holdsForm: Bool

    static func of(
        _ machine: TerminalKit.Machine, bundledBuild: String?, activity: Activity
    ) -> MachineConnection {
        let action = action(for: machine, bundledBuild: bundledBuild)
        var shown = MachineConnection(
            word: machine.state.word, address: machine.target.isEmpty ? machine.name : machine.target, action: action,
            actionEnabled: machine.state != .connecting,
            line: detail(of: machine, action: action, bundledBuild: bundledBuild),
            lineIsError: false, isWorking: machine.state == .connecting, holdsForm: false)
        switch activity {
        case .resting:
            break
        case .working(let progress, let holdsForm):
            shown.line = progress
            shown.isWorking = true
            shown.actionEnabled = false
            shown.holdsForm = holdsForm
        case .succeeded(let result):
            shown.line = result
            shown.isWorking = false
        case .failed(let reason):
            shown.line = reason
            shown.lineIsError = true
            shown.isWorking = false
        }
        return shown
    }

    static func action(for machine: TerminalKit.Machine, bundledBuild: String?) -> Action {
        switch machine.state {
        case .needsLogin: return .logIn
        case .needsUpdate: return .update
        case .connected:
            return MachineFormOverlay.offersUpdate(machine, bundledBuild: bundledBuild) ? .update : .reconnect
        case .connecting, .unreachable: return .reconnect
        }
    }

    private static func detail(of machine: TerminalKit.Machine, action: Action, bundledBuild: String?) -> String {
        switch machine.state {
        case .connected where bundledBuild != nil && machine.build == bundledBuild:
            "Its server matches this Mac's."
        case .connected where machine.build == nil: "Its server is an older ZenTerm release."
        case .connected where action == .update:
            "Its server differs from this Mac's. Updating keeps its programs running."
        case .connected: "Its workspaces are in the sidebar."
        case .connecting: "Reaching \(machine.name)…"
        case .needsLogin: "Log in to reach its workspaces."
        case .needsUpdate: "Its server is older than this Mac's. Updating keeps its programs running."
        case .unreachable: "ZenTerm can't reach it."
        }
    }
}
