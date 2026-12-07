import TerminalKit

// The agents zen-server runs, by terminal address, read from the app's one server connection so they outlast every
// window. A terminal whose program never sent OSC 7501 is not here: the screen-reading fallbacks need a pane.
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
