import Foundation

public enum ManagedAgent: String, CaseIterable, Sendable {
    case claude, pi, agy

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .pi: "Pi"
        case .agy: "Antigravity"
        }
    }

    public var defaultConfigFolder: String {
        switch self {
        case .claude: "~/.claude"
        case .pi: "~/.pi/agent"
        case .agy: "~/.gemini/config/plugins/zen"
        }
    }

    public var configEnvironmentKey: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .pi: "PI_CODING_AGENT_DIR"
        case .agy: nil
        }
    }

    public func configRoot(environment: [String: String]) -> URL {
        if let key = configEnvironmentKey, let folder = environment[key], !folder.isEmpty {
            return URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        }
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(String(defaultConfigFolder.dropFirst(2)))
    }

    public var permitsReplacingEdits: Bool { self == .claude || self == .pi }

    var resourceFolder: String {
        switch self {
        case .claude: "Claude"
        case .pi: "Pi"
        case .agy: "Agy"
        }
    }

    struct OwnedFile {
        let path: String
        let label: String
        var pruneParent = false
        var resourceFolder: String?
        // The Claude Code event settings.json runs it for, with the seconds the agent waits on it.
        var hook: (event: String, timeout: Int)?
        // Builds before an added file check the stamp's version over the files they own, so it covers only those.
        var stamped = true
        // For a skill added since: what the zen skill says from the first build that installs it.
        var skillMention: String?
    }

    var ownedFiles: [OwnedFile] {
        let skill = OwnedFile(
            path: Self.skillPath, label: "the zen skill", pruneParent: true, resourceFolder: ZenGuide.resourceFolder)
        let lesson = OwnedFile(
            path: "skills/zen-learn/SKILL.md", label: "the zen-learn skill", pruneParent: true,
            resourceFolder: "\(ZenGuide.resourceFolder)/zen-learn", stamped: false, skillMention: "zen guide learn")
        switch self {
        case .claude:
            return [
                skill,
                OwnedFile(path: "hooks/zenterm-context.sh", label: "the session hook", hook: ("SessionStart", 5)),
                OwnedFile(
                    path: "hooks/zenterm-prompt.sh", label: "the prompt hook", hook: ("UserPromptSubmit", 2),
                    stamped: false),
                lesson,
            ]
        case .pi: return [OwnedFile(path: "extensions/zenterm.js", label: "the Pi extension")]
        case .agy:
            return [
                OwnedFile(path: BundledAgentFiles.shippedDigestsFileName, label: "the shipped digests"),
                skill,
                OwnedFile(path: "hooks/zenterm-agy-context.sh", label: "the session hook", pruneParent: true),
                OwnedFile(path: "hooks.json", label: "the hook manifest"),
                OwnedFile(path: "plugin.json", label: "the plugin manifest"),
                lesson,
            ]
        }
    }

    var retiredSkillPath: String? { self == .pi ? Self.skillPath : nil }

    static let skillPath = "skills/zen/SKILL.md"

    var stampPath: String {
        switch self {
        case .claude: "hooks/zenterm-context.build"
        case .pi: "extensions/zenterm.build"
        case .agy: "zenterm.build"
        }
    }

    func registrationURL(in root: URL) -> URL? {
        switch self {
        case .claude: root.appendingPathComponent("settings.json")
        case .pi, .agy: nil
        }
    }

    func readRegistration(in root: URL) throws(AgentSetupError) -> HookRegistration? {
        guard let url = registrationURL(in: root) else { return nil }
        let hooks = ownedFiles.compactMap { file in
            file.hook.map {
                HookRegistration.Hook(
                    event: $0.event, script: root.appendingPathComponent(file.path), timeout: $0.timeout)
            }
        }
        return try HookRegistration.read(at: url, hooks: hooks)
    }
}
