#if canImport(ZenTermCore)
    internal import ZenTermCore
#endif

/// The agents ZenTerm has rules for, by the names a program gives itself.
public enum AgentKey {
    /// The agent a name says it is, `claude` for a launch's `claude`, a notification's `Claude Code` or a status
    /// report's `claude-code`. Nil for an empty name or an agent ZenTerm has no rules for.
    public static func of(_ name: String?) -> String? {
        #if canImport(ZenTermCore)
            agentKeyOf(name: name)
        #else
            guard let name = name?.lowercased(), !name.isEmpty else { return nil }
            return known.first { $0.matches(name) }?.key
        #endif
    }

    /// The word an agent is listed by: its key, else the name it reported.
    public static func listed(_ reported: String) -> String {
        #if canImport(ZenTermCore)
            agentKeyListed(reported: reported)
        #else
            of(reported) ?? reported
        #endif
    }

    #if !canImport(ZenTermCore)
        private static let known: [(key: String, matches: @Sendable (String) -> Bool)] = [
            ("claude", { $0.contains("claude") }),
            ("codex", { $0.contains("codex") }),
            ("gemini", { ["gemini", "gemini cli", "gemini-cli"].contains($0) }),
        ]
    #endif
}
