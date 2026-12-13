/// The agents ZenTerm has rules for, by the names a program gives itself.
public enum AgentKey {
    /// The agent a name says it is, `claude` for a launch's `claude`, a notification's `Claude Code` or a status
    /// report's `claude-code`. Nil for an empty name or an agent ZenTerm has no rules for.
    public static func of(_ name: String?) -> String? {
        guard let name = name?.lowercased(), !name.isEmpty else { return nil }
        return known.first { name.contains($0) }
    }

    /// The word an agent is listed by: its key, else the name it reported.
    public static func listed(_ reported: String) -> String { of(reported) ?? reported }

    private static let known = ["claude", "codex", "gemini"]
}
