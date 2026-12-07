import TerminalKit

// The agents zen-server runs, by terminal address, which outlast every window.
@MainActor
final class ServerAgents {
    private(set) var records: [String: TerminalStatusRecord] = [:]
    var onChange: (() -> Void)?

    func update(_ records: [String: TerminalStatusRecord]) {
        guard records != self.records else { return }
        self.records = records
        onChange?()
    }

    // Read the way the sidebar reads a report, so a failed agent waits as a blocked one does.
    var waiting: Set<String> {
        Set(records.filter { $0.value.status.map { AgentStateEngine.state(of: $0.state) == .blocked } == true }.keys)
    }
}
