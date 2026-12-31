import XCTest

@testable import AgentSetup

final class ClaudeSetupTests: XCTestCase {
    private var root: URL!
    private let files = BundledAgentFiles(
        ["skill v1\n", "hook v1\n", "prompt v1\n", "lesson v1\n"].map { Data($0.utf8) })

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-claude-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var setup: AgentSetup { AgentSetup(.claude, files: files, environment: ["CLAUDE_CONFIG_DIR": root.path]) }

    private var skillURL: URL { root.appendingPathComponent("skills/zen/SKILL.md") }
    private var hookURL: URL { root.appendingPathComponent("hooks/zenterm-context.sh") }
    private var settingsURL: URL { root.appendingPathComponent("settings.json") }
    private var stampURL: URL { root.appendingPathComponent("hooks/zenterm-context.build") }
    private var hookCommand: String { HookRegistration.command(for: hookURL) }
    private var promptURL: URL { root.appendingPathComponent("hooks/zenterm-prompt.sh") }
    private var lessonURL: URL { root.appendingPathComponent("skills/zen-start/SKILL.md") }
    private var promptCommand: String { HookRegistration.command(for: promptURL) }

    private func newer(skill: Data? = nil, hook: Data? = nil, prompt: Data? = nil) -> AgentSetup {
        let shipped = Set(files.contents.map(BundledAgentFiles.digest(of:)))
        let contents = [
            skill ?? files.contents[0], hook ?? files.contents[1], prompt ?? files.contents[2], files.contents[3],
        ]
        return AgentSetup(
            .claude, files: BundledAgentFiles(contents, shippedDigests: shipped),
            environment: ["CLAUDE_CONFIG_DIR": root.path])
    }

    private func writeSettings(_ text: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: settingsURL)
    }

    private func settings() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any])
    }

    private func sessionStartCommands() throws -> [String] {
        try commands(of: "SessionStart")
    }

    private func commands(of event: String) throws -> [String] {
        let groups = try XCTUnwrap((settings()["hooks"] as? [String: Any])?[event] as? [[String: Any]])
        return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
    }

    private let unrelated = """
        {
          "model": "opus",
          "permissions": {"allow": ["Bash(ls:*)"]},
          "hooks": {
            "SessionStart": [{"hooks": [{"type": "command", "command": "bash $HOME/.claude/hooks/other.sh"}]}],
            "Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]
          }
        }
        """

    func test_installIntoAnEmptyConfigWritesTheSkillsHooksAndEntries() throws {
        let changes = try setup.install()

        XCTAssertEqual(changes.count, 6)
        XCTAssertEqual(try Data(contentsOf: skillURL), files.contents[0])
        XCTAssertEqual(try Data(contentsOf: hookURL), files.contents[1])
        XCTAssertEqual(try Data(contentsOf: promptURL), files.contents[2])
        XCTAssertEqual(try Data(contentsOf: lessonURL), files.contents[3])
        XCTAssertEqual(try sessionStartCommands(), [hookCommand])
        XCTAssertEqual(try commands(of: "UserPromptSubmit"), [promptCommand])
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_thePromptEntryWaitsTwoSeconds() throws {
        _ = try setup.install()

        let groups = (try settings()["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]]
        let entry = (groups?.first?["hooks"] as? [[String: Any]])?.first
        XCTAssertEqual(entry?["timeout"] as? Int, 2)
    }

    private func removePromptHook() throws {
        try FileManager.default.removeItem(at: promptURL)
        var settings = try settings()
        var hooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        hooks["UserPromptSubmit"] = nil
        settings["hooks"] = hooks
        try Data(JSONSerialization.data(withJSONObject: settings)).write(to: settingsURL)
    }

    func test_anInstallFromBeforeThePromptHookReadsAsOutdatedAndGainsIt() throws {
        _ = try setup.install()
        try removePromptHook()
        let newer = newer(hook: Data("hook v2\n".utf8))

        XCTAssertEqual(try setup.state(), .outdated)
        XCTAssertEqual(try newer.state(), .outdated)
        XCTAssertEqual(
            try newer.install(),
            [
                "Updated the session hook at \(hookURL.path)", "Installed the prompt hook at \(promptURL.path)",
                "Added the UserPromptSubmit entry in \(settingsURL.path)",
            ])
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_aPromptHookAnUpdateCopiedBeforeItsEntryFailedReadsAsOutdated() throws {
        _ = try setup.install()
        let script = try Data(contentsOf: promptURL)
        try removePromptHook()
        try script.write(to: promptURL)

        XCTAssertEqual(try setup.state(), .outdated)
        XCTAssertEqual(try setup.install(), ["Added the UserPromptSubmit entry in \(settingsURL.path)"])
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_aRemovedSessionHookBesideThePromptHookReadsAsEdited() throws {
        _ = try setup.install()
        try FileManager.default.removeItem(at: hookURL)
        var settings = try settings()
        var hooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        hooks["SessionStart"] = nil
        settings["hooks"] = hooks
        try Data(JSONSerialization.data(withJSONObject: settings)).write(to: settingsURL)

        XCTAssertEqual(try setup.state(), .edited)
    }

    func test_aRemovedPromptHookWhoseEntryStaysReadsAsEdited() throws {
        _ = try setup.install()
        try FileManager.default.removeItem(at: promptURL)

        XCTAssertEqual(try setup.state(), .edited)
    }

    func test_anEditedPromptEntryIsUpdatedAndRemovedLikeTheSessionEntry() throws {
        _ = try setup.install()
        let edited = try settingsText().replacingOccurrences(of: "\"timeout\": 2", with: "\"timeout\": 9")
        XCTAssertTrue(edited.contains("\"timeout\": 9"))
        try writeSettings(edited)

        XCTAssertEqual(try setup.state(), .edited)
        XCTAssertEqual(try setup.install(), ["Updated the UserPromptSubmit entry in \(settingsURL.path)"])
        XCTAssertEqual(try setup.state(), .current)
        XCTAssertEqual(
            try setup.remove(),
            [
                "Removed the SessionStart entry from \(settingsURL.path)",
                "Removed the UserPromptSubmit entry from \(settingsURL.path)",
                "Removed the zen skill from \(skillURL.path)", "Removed the session hook from \(hookURL.path)",
                "Removed the prompt hook from \(promptURL.path)",
                "Removed the zen-start skill from \(lessonURL.path)",
            ])
        XCTAssertNil(try settings()["hooks"])
    }

    func test_installKeepsEveryEntryItDidNotWrite() throws {
        try writeSettings(unrelated)

        _ = try setup.install()

        let written = try settings()
        XCTAssertEqual(written["model"] as? String, "opus")
        XCTAssertEqual((written["permissions"] as? [String: Any])?["allow"] as? [String], ["Bash(ls:*)"])
        XCTAssertNotNil((written["hooks"] as? [String: Any])?["Stop"])
        XCTAssertEqual(try sessionStartCommands(), ["bash $HOME/.claude/hooks/other.sh", hookCommand])
    }

    private func settingsText() throws -> String {
        try String(contentsOf: settingsURL, encoding: .utf8)
    }

    func test_installAndRemoveEditOnlyTheHookAndKeepKeyOrderAndIndentation() throws {
        let original = """
            {
                "zeta": true,
                "hooks": {
                    "Stop": [],
                    "SessionStart": [
                        {
                            "matcher": "startup",
                            "hooks": [{"type": "command", "command": "bash other.sh"}]
                        }
                    ]
                },
                "alpha": {"b": 1, "a": 2}
            }

            """
        try writeSettings(original)

        _ = try setup.install()

        let entry = """
            ,
                        {
                            "hooks": [
                                {
                                    "type": "command",
                                    "command": "\(hookCommand)",
                                    "timeout": 5
                                }
                            ]
                        }
                    ],
                    "UserPromptSubmit": [
                        {
                            "hooks": [
                                {
                                    "type": "command",
                                    "command": "\(promptCommand)",
                                    "timeout": 2
                                }
                            ]
                        }

            """
        let end = "\n        ]\n    },"
        XCTAssertEqual(
            try settingsText(),
            original.replacingOccurrences(of: end, with: String(entry.dropLast()) + end))

        _ = try setup.remove()

        XCTAssertEqual(try settingsText(), original)
    }

    func test_installAddsTheHooksKeyLastAndRemoveRestoresTheFile() throws {
        let original = "{\n\t\"zeta\" : 1,\n\t\"alpha\" : 2\n}\n"
        try writeSettings(original)

        _ = try setup.install()

        XCTAssertTrue(try settingsText().hasPrefix("{\n\t\"zeta\" : 1,\n\t\"alpha\" : 2,\n\t\"hooks\" : {\n\t\t"))
        XCTAssertEqual(try sessionStartCommands(), [hookCommand])

        _ = try setup.remove()

        XCTAssertEqual(try settingsText(), original)
    }

    func test_installKeepsAOneLineFileOnOneLine() throws {
        try writeSettings(#"{"zeta":1,"alpha":2}"#)

        _ = try setup.install()

        XCTAssertFalse(try settingsText().contains("\n"))
        XCTAssertEqual(try sessionStartCommands(), [hookCommand])

        _ = try setup.remove()

        XCTAssertEqual(try settingsText(), #"{"zeta":1,"alpha":2}"#)
    }

    func test_removeKeepsAHookSharingTheGroup() throws {
        try writeSettings(
            """
            {"hooks": {"SessionStart": [{"hooks": [
              {"type": "command", "command": "bash $HOME/.claude/hooks/zenterm-context.sh"},
              {"type": "command", "command": "bash other.sh"}
            ]}]}}
            """)

        _ = try setup.remove()

        XCTAssertEqual(
            try settingsText(),
            """
            {"hooks": {"SessionStart": [{"hooks": [
              {"type": "command", "command": "bash other.sh"}
            ]}]}}
            """)
    }

    func test_removingTheFirstHookLeavesTheNextOnItsOwnLine() throws {
        try writeSettings(
            """
            {"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "bash /x/zenterm-context.sh"},
              {"type": "command", "command": "bash other.sh"}
            ]}]}}
            """)

        _ = try setup.remove()

        XCTAssertEqual(
            try settingsText(),
            """
            {"hooks": {"SessionStart": [{"hooks": [
              {"type": "command", "command": "bash other.sh"}
            ]}]}}
            """)
    }

    func test_aRerunChangesNothing() throws {
        try writeSettings(unrelated)
        _ = try setup.install()
        let written = try Data(contentsOf: settingsURL)
        let modified = try FileManager.default.attributesOfItem(atPath: settingsURL.path)[.modificationDate]

        XCTAssertEqual(try setup.install(), [])
        XCTAssertEqual(try Data(contentsOf: settingsURL), written)
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: settingsURL.path)[.modificationDate] as? Date,
            modified as? Date)
    }

    func test_newBundledFilesUpdateOnlyWhatChanged() throws {
        _ = try setup.install()
        let newer = newer(skill: Data("skill v2\n".utf8))

        XCTAssertEqual(try newer.state(), .outdated)
        XCTAssertEqual(try newer.install(), ["Updated the zen skill at \(skillURL.path)"])
        XCTAssertEqual(try Data(contentsOf: skillURL), Data("skill v2\n".utf8))
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_aNewBundledHookReadsAsOutdated() throws {
        _ = try setup.install()
        let newer = newer(hook: Data("hook v2\n".utf8))

        XCTAssertEqual(try newer.state(), .outdated)
        XCTAssertEqual(try newer.install(), ["Updated the session hook at \(hookURL.path)"])
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_aSkillNoBuildShippedReadsAsEdited() throws {
        _ = try setup.install()
        try Data("skill v1\nmy own rule\n".utf8).write(to: skillURL)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .edited)
    }

    func test_aHookNoBuildShippedReadsAsEdited() throws {
        _ = try setup.install()
        try Data("hook v1\necho mine\n".utf8).write(to: hookURL)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .edited)
    }

    func test_anEditMatchingThisBuildReadsAsCurrent() throws {
        _ = try setup.install()
        try Data("skill v2\n".utf8).write(to: skillURL)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .current)
    }

    func test_aRemovedPartReadsAsEdited() throws {
        _ = try setup.install()
        try FileManager.default.removeItem(at: skillURL)
        XCTAssertEqual(try newer(hook: Data("hook v2\n".utf8)).state(), .edited)

        _ = try setup.install()
        try FileManager.default.removeItem(at: settingsURL)
        XCTAssertEqual(try newer(hook: Data("hook v2\n".utf8)).state(), .edited)
    }

    func test_anEditedSessionStartEntryReadsAsEdited() throws {
        _ = try setup.install()
        let edited = try String(contentsOf: settingsURL, encoding: .utf8)
            .replacingOccurrences(of: "\"timeout\": 5", with: "\"timeout\": 10")
        XCTAssertTrue(edited.contains("\"timeout\": 10"))
        try writeSettings(edited)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .edited)
        XCTAssertEqual(try setup.state(), .edited)
    }

    private func build(_ number: Int, skill: String, hook: String = "hook v1\n") -> AgentSetup {
        AgentSetup(
            .claude,
            files: BundledAgentFiles(
                [Data(skill.utf8), Data(hook.utf8), files.contents[2], files.contents[3]], build: number),
            environment: ["CLAUDE_CONFIG_DIR": root.path])
    }

    func test_filesALaterBuildInstalledAreLeftAlone() throws {
        _ = try build(20, skill: "skill v2\n").install()

        XCTAssertEqual(try build(10, skill: "skill v1\n").state(), .newer)
        XCTAssertEqual(try build(20, skill: "skill v2\n").state(), .current)
        XCTAssertEqual(try build(30, skill: "skill v3\n").state(), .edited)
    }

    func test_anEditAfterALaterBuildInstalledReadsAsEdited() throws {
        _ = try build(20, skill: "skill v2\n").install()
        try Data("skill v2\nmy own rule\n".utf8).write(to: skillURL)

        XCTAssertEqual(try build(10, skill: "skill v1\n").state(), .edited)
    }

    func test_anEarlierBuildInstallingAgainTakesTheStamp() throws {
        _ = try build(20, skill: "skill v2\n").install()
        _ = try build(10, skill: "skill v1\n").install()

        XCTAssertEqual(try build(10, skill: "skill v1\n").state(), .current)
        XCTAssertEqual(try build(15, skill: "skill v1.5\n").state(), .edited)
    }

    func test_installReplacesAnEditedSkill() throws {
        _ = try setup.install()
        try Data("my own skill\n".utf8).write(to: skillURL)
        let newer = newer(skill: Data("skill v2\n".utf8))

        XCTAssertEqual(try newer.install(), ["Updated the zen skill at \(skillURL.path)"])
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_installAdoptsAnEntryWiredByHand() throws {
        try writeSettings(
            """
            {"hooks": {"SessionStart": [
              {"hooks": [{"type": "command", "command": "bash $HOME/.claude/hooks/zenterm-context.sh"}]},
              {"hooks": [{"type": "command", "command": "bash $HOME/.claude/hooks/other.sh"}]}
            ]}}
            """)

        XCTAssertEqual(try setup.state(), .edited)
        _ = try setup.install()

        XCTAssertEqual(try sessionStartCommands(), [hookCommand, "bash $HOME/.claude/hooks/other.sh"])
    }

    func test_removeLeavesEveryOtherEntry() throws {
        try writeSettings(unrelated)
        _ = try setup.install()

        XCTAssertEqual(try setup.remove().count, 6)

        XCTAssertFalse(FileManager.default.fileExists(atPath: skillURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: hookURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: promptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lessonURL.deletingLastPathComponent().path))
        XCTAssertEqual(try sessionStartCommands(), ["bash $HOME/.claude/hooks/other.sh"])
        XCTAssertNil((try settings()["hooks"] as? [String: Any])?["UserPromptSubmit"])
        XCTAssertEqual(try settings()["model"] as? String, "opus")
        XCTAssertNotNil((try settings()["hooks"] as? [String: Any])?["Stop"])
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.remove(), [])
    }

    func test_removeDeletesTheStamp() throws {
        _ = try build(20, skill: "skill v2\n").install()
        XCTAssertTrue(FileManager.default.fileExists(atPath: stampURL.path))

        _ = try setup.remove()

        XCTAssertFalse(FileManager.default.fileExists(atPath: stampURL.path))
    }

    func test_removeDropsTheKeysItLeftEmpty() throws {
        try writeSettings(#"{"model": "opus"}"#)
        _ = try setup.install()

        _ = try setup.remove()

        XCTAssertNil(try settings()["hooks"])
        XCTAssertEqual(try settings()["model"] as? String, "opus")
    }

    func test_malformedSettingsRefusesAndWritesNothing() throws {
        let broken = #"{"model": "opus",,}"#
        try writeSettings(broken)

        XCTAssertThrowsError(try setup.install()) { error in
            XCTAssertTrue((error as? AgentSetupError)?.message.contains(self.settingsURL.path) == true)
        }
        XCTAssertThrowsError(try setup.remove())
        XCTAssertThrowsError(try setup.state())
        XCTAssertEqual(String(decoding: try Data(contentsOf: settingsURL), as: UTF8.self), broken)
        XCTAssertFalse(FileManager.default.fileExists(atPath: skillURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: hookURL.path))
    }

    func test_settingsOfTheWrongShapeRefuse() throws {
        try writeSettings(#"{"hooks": {"SessionStart": "bash x.sh"}}"#)

        XCTAssertThrowsError(try setup.install())
        XCTAssertFalse(FileManager.default.fileExists(atPath: skillURL.path))
    }

    func test_settingsThatAreNotUTF8RefuseAndStayAsTheyWere() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf16] {
            let original = try XCTUnwrap(#"{"model": "opus"}"#.data(using: encoding))
            try original.write(to: settingsURL)

            XCTAssertThrowsError(try setup.install())
            XCTAssertEqual(try Data(contentsOf: settingsURL), original)
        }
    }

    func test_aRepeatedKeyOnTheWayToTheHookRefuses() throws {
        let repeated = [
            #"{"hooks": {}, "hooks": {}}"#,
            #"{"hooks": {"SessionStart": [], "SessionStart": []}}"#,
            #"{"hooks": {"SessionStart": [{"hooks": [], "hooks": []}]}}"#,
        ]
        for text in repeated {
            try writeSettings(text)

            XCTAssertThrowsError(try setup.install(), text)
            XCTAssertThrowsError(try setup.remove(), text)
            XCTAssertEqual(try String(contentsOf: settingsURL, encoding: .utf8), text)
        }
    }

    func test_writesThroughASymlinkedSettingsFile() throws {
        let dotfiles = root.appendingPathComponent("dotfiles")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appendingPathComponent("settings.json")
        try Data(#"{"model": "opus"}"#.utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: settingsURL, withDestinationURL: real)

        _ = try setup.install()

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: settingsURL.path), real.path)
        XCTAssertNotNil((try JSONSerialization.jsonObject(with: Data(contentsOf: real)) as? [String: Any])?["hooks"])
    }

    func test_configRootFollowsClaudeConfigDirThenHome() {
        XCTAssertEqual(
            ManagedAgent.claude.configRoot(environment: ["CLAUDE_CONFIG_DIR": "/tmp/c", "HOME": "/Users/me"]).path,
            "/tmp/c")
        XCTAssertEqual(ManagedAgent.claude.configRoot(environment: ["HOME": "/Users/me"]).path, "/Users/me/.claude")
    }
}
