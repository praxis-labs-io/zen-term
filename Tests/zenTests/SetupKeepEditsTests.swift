import AgentSetup
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct SetupKeepEditsTests {
    enum Agent: String, CaseIterable {
        case claude, codex, pi

        var name: String {
            switch self {
            case .claude: "Claude Code"
            case .codex: "Codex"
            case .pi: "Pi"
            }
        }

        var integrationPaths: [String] {
            switch self {
            case .claude: ["hooks/zenterm-context.sh", "hooks/zenterm-context.build", "settings.json"]
            case .codex: ["hooks/zenterm-codex-context.sh", "hooks/zenterm-codex-context.build", "hooks.json"]
            case .pi: ["extensions/zenterm.js", "extensions/zenterm.build"]
            }
        }

        func setup(in root: URL, build: Int, skill: Data, arguments: [String] = []) throws -> [String] {
            let environment = [
                "HOME": root.path, "CLAUDE_CONFIG_DIR": root.path, "CODEX_HOME": root.path,
                "PI_CODING_AGENT_DIR": root.path,
            ]
            let hook = Data("session integration".utf8)
            let digests: Set<String> = ["b224258cadb71bea5d4c8648012906c0670e4e0a7ef5a60ad7d546306b42fb13"]
            let command = try Zen.parseAsRoot(["setup", rawValue] + arguments)
            let files = SessionHookFiles(skill: skill, hook: hook, shippedDigests: digests, build: build)
            switch command {
            case let claude as SetupCommands.Claude:
                return try claude.changes(environment: environment, files: files)
            case let codex as SetupCommands.Codex:
                return try codex.changes(environment: environment, files: files)
            case let pi as SetupCommands.PiAgent:
                let files = PiSetupFiles(skill: skill, extensionFile: hook, shippedDigests: digests, build: build)
                return try pi.changes(environment: environment, files: files)
            default:
                throw ZenFailure.app("Unexpected setup command.")
            }
        }
    }

    private let skill = Data("current skill".utf8)

    private func prepare(_ state: AgentSetupState, for agent: Agent, in root: URL) throws {
        switch state {
        case .notInstalled: break
        case .outdated: _ = try agent.setup(in: root, build: 9, skill: Data("older skill".utf8))
        case .edited:
            _ = try agent.setup(in: root, build: 10, skill: skill)
            try Data([0xff, 0x00, 0x0a]).write(to: root.appendingPathComponent("skills/zen/SKILL.md"))
        case .newer: _ = try agent.setup(in: root, build: 11, skill: Data("newer skill".utf8))
        case .current: _ = try agent.setup(in: root, build: 10, skill: skill)
        }
    }

    @Test(arguments: Agent.allCases, [AgentSetupState.notInstalled, .outdated, .edited, .newer, .current])
    func setupWithKeepEdits(agent: Agent, state: AgentSetupState) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(state, for: agent, in: root)
        let skillPath = root.appendingPathComponent("skills/zen/SKILL.md")
        let paths = [skillPath] + agent.integrationPaths.map { root.appendingPathComponent($0) }
        let original = paths.map { try? Data(contentsOf: $0) }
        let result = try agent.setup(in: root, build: 10, skill: skill, arguments: ["--keep-edits"])
        switch state {
        case .notInstalled, .outdated:
            let verb = state == .notInstalled ? "Installed" : "Updated"
            #expect(result.first == "\(verb) the zen skill at \(skillPath.path)")
            #expect(try Data(contentsOf: skillPath) == skill)
        case .edited, .newer, .current:
            #expect(result.count == 1)
            #expect(result.first?.hasPrefix("Skipped \(agent.name) setup: \(state). ") == true)
            #expect(paths.map { try? Data(contentsOf: $0) } == original)
        }
    }

    @Test(arguments: Agent.allCases, [AgentSetupState.notInstalled, .outdated, .edited, .newer, .current])
    func setupWithoutKeepEdits(agent: Agent, state: AgentSetupState) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(state, for: agent, in: root)
        let skillPath = root.appendingPathComponent("skills/zen/SKILL.md")
        if agent == .codex, state == .edited || state == .newer {
            let paths = [skillPath] + agent.integrationPaths.map { root.appendingPathComponent($0) }
            let original = try paths.map { try Data(contentsOf: $0) }
            #expect(throws: ZenFailure.self) { try agent.setup(in: root, build: 10, skill: skill) }
            #expect(try paths.map { try Data(contentsOf: $0) } == original)
        } else {
            let result = try agent.setup(in: root, build: 10, skill: skill)
            let prefix =
                switch state {
                case .notInstalled: "Installed"
                case .current: "Nothing to change:"
                case .outdated, .edited, .newer: "Updated"
                }
            #expect(result.first?.hasPrefix(prefix) == true)
            #expect(try Data(contentsOf: skillPath) == skill)
        }
    }

    @Test
    func codexSkipsAnUnregisteredUserSkill() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("skills/zen/SKILL.md")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let edited = Data("personal skill".utf8)
        try edited.write(to: path)

        let result = try Agent.codex.setup(in: root, build: 10, skill: Data(), arguments: ["--keep-edits"])
        #expect(result.count == 1)
        #expect(result.first?.hasPrefix("Skipped Codex setup: edited. ") == true)
        #expect(try Data(contentsOf: path) == edited)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("hooks.json").path))
    }

    @Test(arguments: Agent.allCases)
    func removeAndKeepEditsAreMutuallyExclusive(agent: Agent) {
        #expect(throws: (any Error).self) {
            try Zen.parseAsRoot(["setup", agent.rawValue, "--remove", "--keep-edits"])
        }
    }
}
