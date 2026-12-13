import AgentSetup
import XCTest

@testable import zen

final class SetupCommandTests: XCTestCase {
    private var root: URL!
    private let files = ClaudeSetupFiles(skill: Data("skill".utf8), hook: Data("hook".utf8))
    private let piFiles = PiSetupFiles(skill: Data("skill".utf8), extensionFile: Data("extension".utf8))

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-setup-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var environment: [String: String] { ["CLAUDE_CONFIG_DIR": root.path] }

    private func claude(_ arguments: [String] = []) throws -> SetupCommands.Claude {
        try XCTUnwrap(try Zen.parseAsRoot(["setup", "claude"] + arguments) as? SetupCommands.Claude)
    }

    private func pi(_ arguments: [String] = []) throws -> SetupCommands.PiAgent {
        try XCTUnwrap(try Zen.parseAsRoot(["setup", "pi"] + arguments) as? SetupCommands.PiAgent)
    }

    func test_setupThenRerunThenRemove() throws {
        XCTAssertEqual(try claude().changes(environment: environment, files: files).count, 3)
        XCTAssertEqual(
            try claude().changes(environment: environment, files: files),
            ["Nothing to change: zen is set up for Claude Code."])
        XCTAssertEqual(try claude(["--remove"]).changes(environment: environment, files: files).count, 3)
        XCTAssertEqual(
            try claude(["--remove"]).changes(environment: environment, files: files),
            ["Nothing to remove: zen isn't set up for Claude Code."])
    }

    func test_codexSetupPreservesOtherHooksAndUsesItsOwnSkillFolder() throws {
        let config = root.appendingPathComponent("codex")
        let settings = config.appendingPathComponent("hooks.json")
        let skill = config.appendingPathComponent("skills/zen/SKILL.md")
        let environment = ["HOME": root.path, "CODEX_HOME": config.path]
        let existing: [String: Any] = [
            "hooks": ["SessionStart": [["hooks": [["type": "command", "command": "echo other"]]]]]
        ]
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: existing).write(to: settings)
        let install = try XCTUnwrap(try Zen.parseAsRoot(["setup", "codex"]) as? SetupCommands.Codex)
        let remove = try XCTUnwrap(try Zen.parseAsRoot(["setup", "codex", "--remove"]) as? SetupCommands.Codex)

        XCTAssertTrue(try install.changes(environment: environment, files: files).last?.contains("/hooks") == true)
        XCTAssertEqual(try Data(contentsOf: skill), files.skill)
        let installed = try Data(contentsOf: settings)
        XCTAssertTrue(String(decoding: installed, as: UTF8.self).contains("zenterm-codex-context.sh"))
        XCTAssertTrue(String(decoding: installed, as: UTF8.self).contains("echo other"))
        XCTAssertEqual(try install.changes(environment: environment, files: files).count, 2)
        XCTAssertEqual(try Data(contentsOf: settings), installed)

        XCTAssertEqual(try remove.changes(environment: environment, files: files).count, 3)
        let remaining = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary)
        XCTAssertEqual(remaining, existing as NSDictionary)
        XCTAssertFalse(FileManager.default.fileExists(atPath: skill.path))
    }

    func test_codexSetupLeavesAnExistingUserSkillIntact() throws {
        let skill = root.appendingPathComponent(".codex/skills/zen/SKILL.md")
        try FileManager.default.createDirectory(
            at: skill.deletingLastPathComponent(), withIntermediateDirectories: true)
        let userSkill = Data("user skill".utf8)
        try userSkill.write(to: skill)
        let install = try XCTUnwrap(try Zen.parseAsRoot(["setup", "codex"]) as? SetupCommands.Codex)
        let remove = try XCTUnwrap(try Zen.parseAsRoot(["setup", "codex", "--remove"]) as? SetupCommands.Codex)

        XCTAssertThrowsError(try install.changes(environment: ["HOME": root.path], files: files))
        XCTAssertEqual(
            try remove.changes(environment: ["HOME": root.path], files: files),
            ["Nothing to remove: zen isn't set up for Codex."])
        XCTAssertEqual(try Data(contentsOf: skill), userSkill)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".codex/hooks.json").path))
    }

    func test_piSetupThenRerunThenRemove() throws {
        let environment = ["PI_CODING_AGENT_DIR": root.path]

        XCTAssertEqual(try pi().changes(environment: environment, files: piFiles).count, 2)
        XCTAssertEqual(
            try pi().changes(environment: environment, files: piFiles),
            ["Nothing to change: zen is set up for Pi."])
        XCTAssertEqual(try pi(["--remove"]).changes(environment: environment, files: piFiles).count, 2)
        XCTAssertEqual(
            try pi(["--remove"]).changes(environment: environment, files: piFiles),
            ["Nothing to remove: zen isn't set up for Pi."])
    }

    func test_aMalformedSettingsFileIsAnAppError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: root.appendingPathComponent("settings.json"))

        XCTAssertThrowsError(try claude().changes(environment: environment, files: files)) { error in
            XCTAssertEqual((error as? ZenFailure)?.exitCode, ZenFailure.appErrorCode)
        }
    }

    func test_aZenWithoutItsFilesSaysWhereToFindThem() throws {
        XCTAssertThrowsError(try claude().changes(environment: environment, files: nil)) { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains("ZenTerm.app/Contents/MacOS/zen") == true)
        }
        XCTAssertThrowsError(try pi().changes(environment: environment, files: nil)) { error in
            XCTAssertTrue((error as? ZenFailure)?.message.contains("ZenTerm.app/Contents/MacOS/zen") == true)
        }
    }
}
