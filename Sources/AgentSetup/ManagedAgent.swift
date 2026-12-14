import Foundation

public enum ManagedAgent: String, CaseIterable, Sendable {
    case claude, codex, pi, agy

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .pi: "Pi"
        case .agy: "Antigravity"
        }
    }

    public var defaultConfigFolder: String {
        switch self {
        case .claude: "~/.claude"
        case .codex: "~/.codex"
        case .pi: "~/.pi/agent"
        case .agy: "~/.gemini/config/plugins/zen"
        }
    }

    public var configEnvironmentKey: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .pi: "PI_CODING_AGENT_DIR"
        case .agy: nil
        }
    }

    public func configRoot(environment: [String: String]) -> URL {
        configRoots(environment: environment).resolved
    }

    func configRoots(environment: [String: String]) -> (configured: URL, resolved: URL) {
        let root: URL
        if let key = configEnvironmentKey, let folder = environment[key], !folder.isEmpty {
            root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        } else {
            root = Self.home(in: environment).appendingPathComponent(String(defaultConfigFolder.dropFirst(2)))
        }
        return (root, self == .codex ? root.resolvingSymlinksInPath() : root)
    }

    private static func home(in environment: [String: String]) -> URL {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
    }

    public var permitsReplacingEdits: Bool { self == .claude || self == .pi }

    func legacySkill(in environment: [String: String]) -> URL? {
        guard self == .codex else { return nil }
        return Self.home(in: environment).appendingPathComponent(".agents/skills/zen/SKILL.md")
    }

    var resourceFolder: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .pi: "Pi"
        case .agy: "Agy"
        }
    }

    struct OwnedFile {
        let path: String
        let label: String
        var pruneParent = false
    }

    var ownedFiles: [OwnedFile] {
        let skill = OwnedFile(path: "skills/zen/SKILL.md", label: "the zen skill", pruneParent: true)
        switch self {
        case .claude: return [skill, OwnedFile(path: "hooks/zenterm-context.sh", label: "the session hook")]
        case .codex: return [skill, OwnedFile(path: "hooks/zenterm-codex-context.sh", label: "the session hook")]
        case .pi: return [skill, OwnedFile(path: "extensions/zenterm.js", label: "the Pi extension")]
        case .agy:
            return [
                OwnedFile(path: BundledAgentFiles.shippedDigestsFileName, label: "the shipped digests"),
                skill,
                OwnedFile(path: "hooks/zenterm-agy-context.sh", label: "the session hook", pruneParent: true),
                OwnedFile(path: "hooks.json", label: "the hook manifest"),
                OwnedFile(path: "plugin.json", label: "the plugin manifest"),
            ]
        }
    }

    var stampPath: String {
        switch self {
        case .claude: "hooks/zenterm-context.build"
        case .codex: "hooks/zenterm-codex-context.build"
        case .pi: "extensions/zenterm.build"
        case .agy: "zenterm.build"
        }
    }

    func registrationURL(in root: URL) -> URL? {
        switch self {
        case .claude: root.appendingPathComponent("settings.json")
        case .codex: root.appendingPathComponent("hooks.json")
        case .pi, .agy: nil
        }
    }

    func readRegistration(in root: URL) throws(AgentSetupError) -> HookRegistration? {
        guard let url = registrationURL(in: root) else { return nil }
        return try HookRegistration.read(
            at: url, script: root.appendingPathComponent(ownedFiles[1].path),
            matching: self == .codex ? .resolvedPath : .filename)
    }
}
