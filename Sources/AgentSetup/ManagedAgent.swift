import Foundation

public enum ManagedAgent: String, CaseIterable, Sendable {
    case claude, codex, pi

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .pi: "Pi"
        }
    }

    public var defaultConfigFolder: String {
        switch self {
        case .claude: "~/.claude"
        case .codex: "~/.codex"
        case .pi: "~/.pi/agent"
        }
    }

    public var configEnvironmentKey: String {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .pi: "PI_CODING_AGENT_DIR"
        }
    }

    public func configRoot(environment: [String: String]) -> URL {
        let root: URL
        if let folder = environment[configEnvironmentKey], !folder.isEmpty {
            root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        } else {
            root = Self.home(in: environment).appendingPathComponent(String(defaultConfigFolder.dropFirst(2)))
        }
        return self == .codex ? root.resolvingSymlinksInPath() : root
    }

    private static func home(in environment: [String: String]) -> URL {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
    }

    public var permitsReplacingEdits: Bool { self != .codex }

    func legacySkill(in environment: [String: String]) -> URL? {
        guard self == .codex else { return nil }
        return Self.home(in: environment).appendingPathComponent(".agents/skills/zen/SKILL.md")
    }

    var resourceFolder: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .pi: "Pi"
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
        }
    }

    var stampPath: String {
        switch self {
        case .claude: "hooks/zenterm-context.build"
        case .codex: "hooks/zenterm-codex-context.build"
        case .pi: "extensions/zenterm.build"
        }
    }

    func readRegistration(in root: URL) throws(AgentSetupError) -> HookRegistration? {
        let settingsPath: String
        let matching: HookRegistration.Matching
        switch self {
        case .claude:
            settingsPath = "settings.json"
            matching = .filename
        case .codex:
            settingsPath = "hooks.json"
            matching = .resolvedPath
        case .pi:
            return nil
        }
        return try HookRegistration.read(
            at: root.appendingPathComponent(settingsPath),
            script: root.appendingPathComponent(ownedFiles[1].path), matching: matching)
    }
}
