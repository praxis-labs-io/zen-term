public enum AgentSetupState: Equatable, Sendable {
    case notInstalled
    case outdated
    case edited
    case newer
    case current

    public var skipReason: String? {
        switch self {
        case .notInstalled, .outdated: return nil
        case .edited: return "edited. Files or hook settings differ from the shipped integration."
        case .newer: return "newer. A newer ZenTerm build installed this integration."
        case .current: return "current. The installed integration matches this build."
        }
    }
}
