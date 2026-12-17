import AgentSetup
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct SetupKeepEditsTests {
    private static let agents: [ManagedAgent] = [.claude, .codex, .pi]

    private let skill = Data("current skill".utf8)

    private func setup(
        _ agent: ManagedAgent, in root: URL, build: Int, skill: Data, arguments: [String] = []
    ) throws -> [String] {
        let configKey = try #require(agent.configEnvironmentKey)
        let environment = ["HOME": root.path, configKey: root.path]
        let digests: Set<String> = ["b224258cadb71bea5d4c8648012906c0670e4e0a7ef5a60ad7d546306b42fb13"]
        let files = BundledAgentFiles([skill, Data("session integration".utf8)], shippedDigests: digests, build: build)
        let command = try #require(
            try Zen.parseAsRoot(["setup", agent.rawValue] + arguments) as? any AgentSetupCommand)
        return try command.changes(environment: environment, files: files)
    }

    private func installedPaths(in root: URL) throws -> [URL] {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        return try (files?.allObjects as? [URL] ?? [])
            .filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
            .sorted { $0.path < $1.path }
    }

    private func prepare(_ state: AgentSetupState, for agent: ManagedAgent, in root: URL) throws {
        switch state {
        case .notInstalled: break
        case .outdated: _ = try setup(agent, in: root, build: 9, skill: Data("older skill".utf8))
        case .edited:
            _ = try setup(agent, in: root, build: 10, skill: skill)
            try Data([0xff, 0x00, 0x0a]).write(to: root.appendingPathComponent("skills/zen/SKILL.md"))
        case .newer: _ = try setup(agent, in: root, build: 11, skill: Data("newer skill".utf8))
        case .current: _ = try setup(agent, in: root, build: 10, skill: skill)
        }
    }

    @Test(arguments: agents, [AgentSetupState.notInstalled, .outdated, .edited, .newer, .current])
    func setupWithKeepEdits(agent: ManagedAgent, state: AgentSetupState) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(state, for: agent, in: root)
        let skillPath = root.appendingPathComponent("skills/zen/SKILL.md")
        let paths = try installedPaths(in: root)
        let original = try paths.map { try Data(contentsOf: $0) }
        let result = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])
        switch state {
        case .notInstalled, .outdated:
            let verb = state == .notInstalled ? "Installed" : "Updated"
            #expect(result.first == "\(verb) the zen skill at \(skillPath.path)")
            #expect(try Data(contentsOf: skillPath) == skill)
        case .edited, .newer, .current:
            #expect(result.count == 1)
            #expect(result.first?.hasPrefix("Skipped \(agent.displayName) setup: \(state). ") == true)
            #expect(result.first?.contains("Run `zen setup \(agent.rawValue)`") == (state == .newer))
            #expect(try installedPaths(in: root) == paths)
            #expect(try paths.map { try Data(contentsOf: $0) } == original)
        }
    }

    @Test(arguments: agents, [AgentSetupState.notInstalled, .outdated, .edited, .newer, .current])
    func setupWithoutKeepEdits(agent: ManagedAgent, state: AgentSetupState) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(state, for: agent, in: root)
        let skillPath = root.appendingPathComponent("skills/zen/SKILL.md")
        if agent == .codex, state == .edited {
            let paths = try installedPaths(in: root)
            let original = try paths.map { try Data(contentsOf: $0) }
            #expect(throws: ZenFailure.self) { try setup(agent, in: root, build: 10, skill: skill) }
            #expect(try paths.map { try Data(contentsOf: $0) } == original)
        } else {
            let result = try setup(agent, in: root, build: 10, skill: skill)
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
    func antigravityReplacesANewerCopyOnlyWhenAskedAndUnedited() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent(".gemini/config/plugins/zen/skills/zen/SKILL.md")
        func setup(build: Int, skill: Data, _ arguments: String...) throws -> String? {
            let rest = ["script", "hooks", "manifest"].map { Data($0.utf8) }
            let files = BundledAgentFiles([Data("digests".utf8), skill] + rest, build: build)
            let command = try #require(
                try Zen.parseAsRoot(["setup", "agy"] + arguments) as? any AgentSetupCommand)
            return try command.changes(environment: ["HOME": root.path], files: files).first
        }
        let newer = Data("newer skill".utf8)
        _ = try setup(build: 11, skill: newer)

        let skipped = try setup(build: 10, skill: skill, "--keep-edits")
        #expect(skipped?.hasPrefix("Skipped Antigravity setup: newer. ") == true)
        #expect(skipped?.contains("Run `zen setup agy`") == true)
        #expect(try Data(contentsOf: path) == newer)

        let edited = Data("my skill".utf8)
        try edited.write(to: path)
        let skippedEdit = try setup(build: 10, skill: skill, "--keep-edits")
        #expect(skippedEdit?.hasPrefix("Skipped Antigravity setup: edited. ") == true)
        #expect(throws: ZenFailure.self) { try setup(build: 10, skill: skill) }
        #expect(try Data(contentsOf: path) == edited)

        try newer.write(to: path)
        #expect(try setup(build: 10, skill: skill) == "Updated the zen skill at \(path.path)")
        #expect(try Data(contentsOf: path) == skill)
    }

    @Test
    func codexSkipsAnUnregisteredUserSkill() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("skills/zen/SKILL.md")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let edited = Data("personal skill".utf8)
        try edited.write(to: path)

        let result = try setup(.codex, in: root, build: 10, skill: Data(), arguments: ["--keep-edits"])
        #expect(result.count == 1)
        #expect(result.first?.hasPrefix("Skipped Codex setup: edited. ") == true)
        #expect(try Data(contentsOf: path) == edited)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("hooks.json").path))
    }

    @Test(arguments: agents)
    func setupResumesWhenOnlyTheShippedSkillWasWritten(agent: ManagedAgent) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("skills/zen/SKILL.md")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try skill.write(to: path)

        let result = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])
        let retry = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Installed ") == true)
        #expect(try Data(contentsOf: path) == skill)
        #expect(retry.first?.hasPrefix("Skipped \(agent.displayName) setup: current.") == true)
    }

    @Test
    func setupSkipsAnInterruptedInstallWithAnUnreadableStamp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("skills/zen/SKILL.md")
        let stamp = root.appendingPathComponent("hooks/zenterm-context.build")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stamp, withIntermediateDirectories: true)
        try skill.write(to: path)

        let result = try setup(.claude, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Skipped Claude Code setup: edited.") == true)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("hooks/zenterm-context.sh").path))
    }

    @Test
    func setupAcceptsAParentComponentInTheConfigPath() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let config = URL(fileURLWithPath: nested.path + "/../config")

        let result = try setup(.claude, in: config, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Installed the zen skill") == true)
        #expect(try Data(contentsOf: root.appendingPathComponent("config/skills/zen/SKILL.md")) == skill)
    }

    #if os(macOS)
        @Test
        func setupAcceptsAnEquivalentMacOSTemporaryDirectoryPath() throws {
            let name = UUID().uuidString
            let root = URL(fileURLWithPath: "/tmp/" + name)
            defer { try? FileManager.default.removeItem(at: root) }
            let config = URL(fileURLWithPath: "/./tmp/" + name)

            let result = try setup(.claude, in: config, build: 10, skill: skill, arguments: ["--keep-edits"])

            #expect(result.first?.hasPrefix("Installed the zen skill") == true)
            #expect(try Data(contentsOf: root.appendingPathComponent("skills/zen/SKILL.md")) == skill)
        }
    #endif

    @Test(arguments: agents, [false, true])
    func setupPreservesSymbolicLinks(agent: ManagedAgent, targetExists: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("skills/zen/SKILL.md")
        let target = root.appendingPathComponent("managed-skill.md")
        if targetExists {
            try prepare(.outdated, for: agent, in: root)
            try FileManager.default.moveItem(at: path, to: target)
        } else {
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: target)

        let result = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.count == 1)
        #expect(result.first?.hasPrefix("Skipped \(agent.displayName) setup: edited. ") == true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: path.path) == target.path)
        #expect(FileManager.default.fileExists(atPath: target.path) == targetExists)
    }

    @Test(arguments: agents)
    func setupPreservesFilesInsideSymbolicLinks(agent: ManagedAgent) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(.outdated, for: agent, in: root)
        let folder = root.appendingPathComponent("skills/zen")
        let target = root.appendingPathComponent("managed-skill")
        try FileManager.default.moveItem(at: folder, to: target)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target)

        let result = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Skipped \(agent.displayName) setup: edited. ") == true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.path) == target.path)
        #expect(try Data(contentsOf: target.appendingPathComponent("SKILL.md")) == Data("older skill".utf8))
    }

    @Test(arguments: agents, [false, true])
    func setupPreservesFilesInALinkedConfigPath(agent: ManagedAgent, linkIsAncestor: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("managed-config")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("config")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        let config = linkIsAncestor ? alias.appendingPathComponent("config") : alias
        try prepare(.outdated, for: agent, in: config)

        let result = try setup(agent, in: config, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Skipped \(agent.displayName) setup: edited. ") == true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: alias.path) == target.path)
        #expect(try Data(contentsOf: config.appendingPathComponent("skills/zen/SKILL.md")) == Data("older skill".utf8))
    }

    @Test(arguments: [ManagedAgent.claude, .codex], [false, true])
    func setupPreservesMalformedSettings(agent: ManagedAgent, linked: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent(agent == .codex ? "hooks.json" : "settings.json")
        let target = linked ? root.appendingPathComponent("managed-settings.json") : path
        let malformed = Data("{".utf8)
        try malformed.write(to: target)
        if linked { try FileManager.default.createSymbolicLink(at: path, withDestinationURL: target) }

        let result = try setup(agent, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(result.first?.hasPrefix("Skipped \(agent.displayName) setup: edited. ") == true)
        #expect(try Data(contentsOf: target) == malformed)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("skills/zen/SKILL.md").path))
    }

    @Test
    func codexPreservesTheSharedLegacySkillDuringRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try prepare(.outdated, for: .codex, in: root)
        let installed = root.appendingPathComponent("skills/zen/SKILL.md")
        let legacy = root.appendingPathComponent(".agents/skills/zen/SKILL.md")
        try FileManager.default.createDirectory(
            at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: installed, to: legacy)

        _ = try setup(.codex, in: root, build: 10, skill: skill, arguments: ["--keep-edits"])

        #expect(try Data(contentsOf: installed) == skill)
        #expect(try Data(contentsOf: legacy) == Data("older skill".utf8))
    }

    @Test(arguments: agents)
    func removeAndKeepEditsAreMutuallyExclusive(agent: ManagedAgent) {
        #expect(throws: (any Error).self) {
            try Zen.parseAsRoot(["setup", agent.rawValue, "--remove", "--keep-edits"])
        }
    }
}
