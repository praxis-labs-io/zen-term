import TerminalKit

extension TerminalKit.Machine.State {
    var word: String {
        switch self {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .needsLogin: "Needs Login"
        case .needsUpdate: "Needs Update"
        case .unreachable: "Not Connected"
        }
    }
}
