public enum AgentSetupState: Equatable, Sendable {
    case notInstalled, outdated, edited, newer, conflict, current
}
