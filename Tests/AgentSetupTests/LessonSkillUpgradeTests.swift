import XCTest

@testable import AgentSetup

final class LessonSkillUpgradeTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("zt-lesson-\(UUID().uuidString)")
    private let agents: [ManagedAgent] = [.claude, .agy]
    private let oldSkill = "skill v1\n"
    private let newSkill = "skill v2, which names `zen guide start`\n"

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
        try super.tearDownWithError()
    }

    private func setup(_ agent: ManagedAgent, skill: String, lesson: String = "lesson v1\n", build: Int) -> AgentSetup {
        let contents = agent.ownedFiles.map { file in
            switch file.path {
            case ManagedAgent.skillPath: Data(skill.utf8)
            case "skills/zen-start/SKILL.md": Data(lesson.utf8)
            default: Data("\(file.label)\n".utf8)
            }
        }
        let paths = agent.ownedFiles.map { agent == .agy ? $0.path : nil }
        var shipped = Set(zip(contents, paths).map { BundledAgentFiles.digestEntry(of: $0, at: $1) })
        let skillPath = agent == .agy ? ManagedAgent.skillPath : nil
        for text in [oldSkill, newSkill] {
            shipped.insert(BundledAgentFiles.digestEntry(of: Data(text.utf8), at: skillPath))
        }
        return AgentSetup(
            agent, files: BundledAgentFiles(contents, shippedDigests: shipped, build: build),
            environment: ["HOME": home.path])
    }

    private func url(_ path: String, for agent: ManagedAgent) -> URL {
        agent.configRoot(environment: ["HOME": home.path]).appendingPathComponent(path)
    }

    private func lessonURL(for agent: ManagedAgent) -> URL { url("skills/zen-start/SKILL.md", for: agent) }

    private func installFromBeforeTheLesson(_ agent: ManagedAgent, skill: String? = nil, build: Int = 10) throws {
        _ = try setup(agent, skill: skill ?? oldSkill, build: build).install()
        try FileManager.default.removeItem(at: lessonURL(for: agent).deletingLastPathComponent())
        guard agent == .agy else { return }
        let stamp = url(agent.stampPath, for: agent)
        let lines = try String(contentsOf: stamp, encoding: .utf8).split(separator: "\n")
        try Data((lines.filter { !$0.hasSuffix("zen-start/SKILL.md") }.joined(separator: "\n") + "\n").utf8)
            .write(to: stamp)
    }

    func test_anInstallFromBeforeTheLessonIsOutdated_andTheUpdateAddsIt() throws {
        for agent in agents {
            try installFromBeforeTheLesson(agent)
            let current = setup(agent, skill: newSkill, build: 20)

            XCTAssertEqual(try current.startupState(), .outdated, agent.rawValue)
            XCTAssertEqual(try current.startupState(preservingLinks: true), .outdated, agent.rawValue)
            XCTAssertTrue(
                try current.install().contains("Installed the zen-start skill at \(lessonURL(for: agent).path)"))
            XCTAssertEqual(try current.state(), .current, agent.rawValue)
        }
    }

    func test_aClaudeInstallFromBeforeThePromptHookAndTheLessonGainsBoth() throws {
        try installFromBeforeTheLesson(.claude)
        try FileManager.default.removeItem(at: url("hooks/zenterm-prompt.sh", for: .claude))
        let settings = url("settings.json", for: .claude)
        let sessionStart = HookRegistration.Hook(
            event: "SessionStart", script: url("hooks/zenterm-context.sh", for: .claude), timeout: 5)
        try FileManager.default.removeItem(at: settings)
        var registration = try HookRegistration.read(at: settings, hooks: [sessionStart])
        _ = registration.register()
        try registration.write()
        let current = setup(.claude, skill: newSkill, build: 20)

        XCTAssertEqual(try current.startupState(), .outdated)
        XCTAssertEqual(
            try current.install().filter { !$0.hasPrefix("Updated") },
            [
                "Installed the zen-start skill at \(lessonURL(for: .claude).path)",
                "Installed the prompt hook at \(url("hooks/zenterm-prompt.sh", for: .claude).path)",
                "Added the UserPromptSubmit entry in \(settings.path)",
            ])
        XCTAssertEqual(try current.state(), .current)
    }

    func test_anUpdateThatCannotAddTheLessonStaysOutdatedAndFinishesLater() throws {
        for agent in agents {
            try installFromBeforeTheLesson(agent)
            let current = setup(agent, skill: newSkill, build: 20)
            let skills = url("skills", for: agent).path
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: skills)
            XCTAssertThrowsError(try current.install(), agent.rawValue)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: skills)

            XCTAssertEqual(try current.startupState(), .outdated, agent.rawValue)
            _ = try current.install()
            XCTAssertEqual(try current.state(), .current, agent.rawValue)
        }
    }

    func test_aLessonTheUserRemovedReadsAsEdited_onThisBuildAndTheNext() throws {
        for agent in agents {
            let current = setup(agent, skill: newSkill, build: 20)
            _ = try current.install()
            try FileManager.default.removeItem(at: lessonURL(for: agent))

            XCTAssertEqual(try current.startupState(), .edited, agent.rawValue)
            let next = setup(agent, skill: newSkill + "v3\n", build: 30)
            XCTAssertEqual(try next.startupState(), .edited, agent.rawValue)
        }
    }

    func test_anEditedSkillFromBeforeTheLessonReadsAsEdited() throws {
        for agent in agents {
            try installFromBeforeTheLesson(agent)
            try Data("my own skill\n".utf8).write(to: url(ManagedAgent.skillPath, for: agent))

            XCTAssertEqual(try setup(agent, skill: newSkill, build: 20).startupState(), .edited, agent.rawValue)
        }
    }

    func test_aLessonSkillOfTheUsersOwnReadsAsEdited() throws {
        for agent in agents {
            try installFromBeforeTheLesson(agent)
            let lesson = lessonURL(for: agent)
            try FileManager.default.createDirectory(
                at: lesson.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("my own lesson\n".utf8).write(to: lesson)

            XCTAssertEqual(try setup(agent, skill: newSkill, build: 20).startupState(), .edited, agent.rawValue)
        }
    }

    func test_anInstallANewerBuildMadeWithoutTheLessonIsLeftAlone() throws {
        for agent in agents {
            try installFromBeforeTheLesson(agent, skill: "skill v9\n", build: 30)

            XCTAssertEqual(try setup(agent, skill: newSkill, build: 20).startupState(), .newer, agent.rawValue)
        }
    }

    func test_claudesStampCoversOnlyTheFilesOlderBuildsCheck() throws {
        let current = setup(.claude, skill: newSkill, build: 20)
        _ = try current.install()

        let version = BundledAgentFiles.version(of: Array(current.files.contents.prefix(2)))
        XCTAssertEqual(
            try String(contentsOf: url(ManagedAgent.claude.stampPath, for: .claude), encoding: .utf8),
            "20 \(version)\n")
    }

    func test_theShippedSkillNamesTheLesson() throws {
        let zen = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("zen")
        for agent in agents {
            let files = try XCTUnwrap(BundledAgentFiles.bundled(for: agent, beside: zen))
            let index = try XCTUnwrap(agent.ownedFiles.firstIndex { $0.path == ManagedAgent.skillPath })
            let skill = String(decoding: files.contents[index], as: UTF8.self)
            for mention in agent.ownedFiles.compactMap(\.skillMention) {
                XCTAssertTrue(skill.contains(mention), "\(agent.rawValue): \(mention)")
            }
        }
    }
}
