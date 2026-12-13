import Foundation
import XCTest

@testable import AgentSetup

final class CodexSetupTests: XCTestCase {
    private var root: URL!
    private let files = SessionHookFiles(skill: Data("skill".utf8), hook: Data("hook".utf8), build: 10)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func setup(in home: URL, files: SessionHookFiles? = nil) -> SessionHookSetup {
        SessionHookSetup.codex(environment: ["HOME": root.path, "CODEX_HOME": home.path], files: files ?? self.files)
    }

    func test_removingADifferentCodexHomeKeepsTheInstalledSkill() throws {
        let installed = setup(in: root.appendingPathComponent("installed"))
        let other = setup(in: root.appendingPathComponent("other"))
        _ = try installed.install()

        XCTAssertEqual(try other.state(), .notInstalled)
        XCTAssertTrue(try other.remove().isEmpty)
        XCTAssertEqual(try installed.state(), .current)
    }

    func test_aliasAndCustomHookSettingsSurviveReinstallAndAllowRemoval() throws {
        let home = root.appendingPathComponent("codex's config")
        let alias = root.appendingPathComponent("alias's config")
        let installed = setup(in: home)
        _ = try installed.install()
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: home)
        let aliasHook = alias.appendingPathComponent("hooks/zenterm-codex-context.sh")
        let config = [
            "hooks": [
                "SessionStart": [
                    [
                        "matcher": "resume",
                        "hooks": [
                            [
                                "type": "command", "command": ClaudeSettings.command(for: aliasHook),
                                "timeout": 17,
                            ]
                        ],
                    ]
                ]
            ]
        ]
        let customized = try JSONSerialization.data(withJSONObject: config)
        try customized.write(to: installed.settingsURL)

        let throughAlias = setup(in: alias)
        XCTAssertEqual(try throughAlias.state(), .current)
        XCTAssertTrue(try throughAlias.install().isEmpty)
        XCTAssertEqual(try Data(contentsOf: installed.settingsURL), customized)

        _ = try throughAlias.remove()
        XCTAssertEqual(try installed.state(), .notInstalled)
        XCTAssertFalse(String(decoding: try Data(contentsOf: installed.settingsURL), as: UTF8.self).contains("resume"))
    }

    func test_removalUnregistersAnEditedHookAndKeepsTheEditedFile() throws {
        let installed = setup(in: root.appendingPathComponent("codex"))
        _ = try installed.install()
        let edited = Data("local hook edits".utf8)
        try edited.write(to: installed.hookURL)
        XCTAssertEqual(try installed.state(), .edited)

        _ = try installed.remove()

        XCTAssertEqual(try installed.state(), .notInstalled)
        XCTAssertEqual(try Data(contentsOf: installed.hookURL), edited)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.skillURL.path))
        XCTAssertFalse(
            String(decoding: try Data(contentsOf: installed.settingsURL), as: UTF8.self).contains("SessionStart"))
    }

    func test_existingHookMigratesOnlyAShippedLegacySkill() throws {
        let installed = setup(in: root.appendingPathComponent("codex"))
        _ = try installed.install()
        let legacy = root.appendingPathComponent(".agents/skills/zen/SKILL.md")
        try FileManager.default.createDirectory(
            at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: installed.skillURL, to: legacy)

        _ = try installed.install()

        XCTAssertEqual(try installed.state(), .current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func test_migrationKeepsAnEditedLegacySkill() throws {
        let installed = setup(in: root.appendingPathComponent("codex"))
        _ = try installed.install()
        let legacy = root.appendingPathComponent(".agents/skills/zen/SKILL.md")
        try FileManager.default.createDirectory(
            at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: installed.skillURL, to: legacy)
        let edit = Data("my skill".utf8)
        try edit.write(to: legacy)

        _ = try installed.install()
        _ = try installed.remove()

        XCTAssertEqual(try Data(contentsOf: legacy), edit)
    }

    func test_olderBuildCanRemoveANewerVerifiedInstallation() throws {
        let home = root.appendingPathComponent("codex")
        let newer = SessionHookFiles(skill: Data("new skill".utf8), hook: Data("new hook".utf8), build: 20)
        _ = try setup(in: home, files: newer).install()
        let installed = setup(in: home)
        XCTAssertEqual(try installed.state(), .newer)
        try FileManager.default.removeItem(at: installed.settingsURL)
        XCTAssertEqual(try installed.state(), .newer)

        XCTAssertEqual(try installed.remove().count, 2)

        XCTAssertEqual(try installed.state(), .notInstalled)
    }
}
