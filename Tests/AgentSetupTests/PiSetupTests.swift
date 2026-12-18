import XCTest

@testable import AgentSetup

final class PiSetupTests: XCTestCase {
    private static let oldSkill = Data("skill v1\n".utf8)
    private static let oldExtension = Data("extension v1\n".utf8)

    private var root: URL!
    private let files = BundledAgentFiles(
        [Data("extension v2\n".utf8)],
        shippedDigests: [
            BundledAgentFiles.digestEntry(of: oldSkill, at: "skills/zen/SKILL.md"),
            BundledAgentFiles.digest(of: oldExtension),
        ], build: 20)

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("zt-pi-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var setup: AgentSetup { setup(with: files) }

    private func setup(with files: BundledAgentFiles) -> AgentSetup {
        AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path])
    }

    private var skillURL: URL { root.appendingPathComponent("skills/zen/SKILL.md") }
    private var extensionURL: URL { root.appendingPathComponent("extensions/zenterm.js") }
    private var stampURL: URL { root.appendingPathComponent("extensions/zenterm.build") }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func installPriorPair(
        skill: Data = oldSkill, extensionFile: Data = oldExtension, build: Int = 10
    ) throws {
        try write(skill, to: skillURL)
        try write(extensionFile, to: extensionURL)
        let version = BundledAgentFiles.version(of: [skill, extensionFile])
        try write(Data("\(build) \(version)\n".utf8), to: stampURL)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func test_installIntoAnEmptyConfigWritesOnlyTheExtension() throws {
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.install(), ["Installed the Pi extension at \(extensionURL.path)"])
        XCTAssertEqual(try Data(contentsOf: extensionURL), files.contents[0])
        XCTAssertFalse(exists(root.appendingPathComponent("skills")))
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_anUntouchedPriorPairUpgradesToTheExtensionAlone_andARerunDoesNothing() throws {
        try installPriorPair()
        XCTAssertEqual(try setup.state(), .outdated)
        XCTAssertEqual(try setup.startupState(preservingLinks: true), .outdated)

        XCTAssertEqual(
            try setup.install(),
            [
                "Updated the Pi extension at \(extensionURL.path)",
                "Removed the zen skill from \(skillURL.path)",
            ])

        XCTAssertFalse(exists(skillURL.deletingLastPathComponent()))
        XCTAssertTrue(exists(root.appendingPathComponent("skills")))
        XCTAssertEqual(try setup.state(), .current)
        XCTAssertNil(try setup.keptSkill())
        XCTAssertEqual(try setup.install(), [])
    }

    func test_theUpgradeKeepsFilesBesideTheOldSkill() throws {
        try installPriorPair()
        let neighbors = ["skills/zen/notes.md", "skills/mine/SKILL.md", "extensions/mine.ts"]
            .map(root.appendingPathComponent)
        for url in neighbors { try write(Data("mine".utf8), to: url) }

        _ = try setup.install()

        XCTAssertFalse(exists(skillURL))
        for url in neighbors { XCTAssertTrue(exists(url), url.path) }
    }

    func test_anUpgradeInterruptedBeforeTheSkillWentIsFinishedByTheNext() throws {
        for stampWasWritten in [false, true] {
            try installPriorPair()
            try write(files.contents[0], to: extensionURL)
            if stampWasWritten { try write(Data("20 \(files.version)\n".utf8), to: stampURL) }

            XCTAssertEqual(try setup.startupState(preservingLinks: true), .outdated)
            XCTAssertEqual(try setup.install(), ["Removed the zen skill from \(skillURL.path)"])
            XCTAssertEqual(try setup.state(), .current)
        }
    }

    func test_aFailedExtensionWriteLeavesTheOldSkill() throws {
        try write(Self.oldSkill, to: skillURL)
        try write(Data(), to: root.appendingPathComponent("extensions"))

        XCTAssertThrowsError(try setup.install())
        XCTAssertEqual(try Data(contentsOf: skillURL), Self.oldSkill)
    }

    func test_extensionBytesAtTheRetiredSkillPathAreNotOwnedAsASkill() throws {
        try installPriorPair(skill: Self.oldExtension)

        _ = try setup.install()

        XCTAssertEqual(try Data(contentsOf: skillURL), Self.oldExtension)
        XCTAssertEqual(try setup.state(), .conflict)
    }

    func test_anUnreadableRetiredSkillDoesNotBlockTheExtensionUpdate() throws {
        try installPriorPair()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: skillURL.path)

        XCTAssertEqual(try setup.state(), .outdated)
        _ = try setup.install()

        XCTAssertTrue(exists(skillURL))
        XCTAssertEqual(try setup.state(), .conflict)
    }

    func test_anEditedOldSkillIsKeptWhileRecognizedExtensionsUpdate() throws {
        try installPriorPair()
        let edited = Data("my own skill\n".utf8)
        try write(edited, to: skillURL)
        XCTAssertEqual(try setup.state(), .outdated)

        XCTAssertEqual(try setup.install(), ["Updated the Pi extension at \(extensionURL.path)"])

        XCTAssertEqual(try Data(contentsOf: skillURL), edited)
        XCTAssertEqual(try setup.state(), .conflict)
        XCTAssertEqual(try setup.keptSkill(), skillURL)
        XCTAssertEqual(try setup.install(), [])

        let newerFiles = BundledAgentFiles(
            [Data("extension v3\n".utf8)],
            shippedDigests: files.shippedDigests.union([BundledAgentFiles.digest(of: files.contents[0])]), build: 30)
        let newer = setup(with: newerFiles)
        XCTAssertEqual(try newer.startupState(preservingLinks: true), .outdated)
        XCTAssertEqual(try newer.install(), ["Updated the Pi extension at \(extensionURL.path)"])
        XCTAssertEqual(try Data(contentsOf: skillURL), edited)
        XCTAssertEqual(try newer.state(), .conflict)

        try FileManager.default.removeItem(at: skillURL)
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_aLinkedOldSkillIsKept_evenWhenItsContentsShipped() throws {
        for linked in ["skills/zen/SKILL.md", "skills/zen", "skills"] {
            try? FileManager.default.removeItem(at: root)
            try installPriorPair()
            let link = root.appendingPathComponent(linked)
            let target = root.appendingPathComponent("managed")
            try FileManager.default.moveItem(at: link, to: target)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            XCTAssertEqual(try setup.state(), .outdated, linked)

            _ = try setup.install()

            XCTAssertEqual(try Data(contentsOf: skillURL), Self.oldSkill, linked)
            XCTAssertEqual(try setup.state(), .conflict, linked)
        }
    }

    func test_aDanglingRetiredSkillLinkIsReportedAndKept() throws {
        try FileManager.default.createDirectory(
            at: skillURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: skillURL, withDestinationURL: root.appendingPathComponent("missing-skill"))

        _ = try setup.install()

        XCTAssertEqual(try setup.keptSkill(), skillURL)
        XCTAssertEqual(try setup.state(), .conflict)
    }

    func test_aSkillBehindALinkedConfigRootIsKept() throws {
        let link = root!
        let target = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("zt-pi-target-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: target) }
        root = target
        try installPriorPair()
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        root = link

        XCTAssertEqual(try setup.startupState(preservingLinks: true), .edited)
        _ = try setup.install()

        XCTAssertEqual(try Data(contentsOf: skillURL), Self.oldSkill)
        XCTAssertEqual(try setup.state(), .conflict)
    }

    func test_anEmptyLinkedConfigRootDoesNotInventARetiredSkill() throws {
        let link = root!
        let target = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("zt-pi-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: target) }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        root = link

        _ = try setup.install()

        XCTAssertEqual(try setup.state(), .current)
        XCTAssertNil(try setup.keptSkill())
    }

    func test_aPairANewerBuildInstalledIsLeftAlone() throws {
        let newerSkill = Data("skill v3\n".utf8)
        for extensionFile in [Data("extension v3\n".utf8), files.contents[0]] {
            try installPriorPair(skill: newerSkill, extensionFile: extensionFile, build: 30)
            XCTAssertEqual(try setup.state(), .newer)
        }

        _ = try setup.install(replacingAnyBuild: true)
        XCTAssertEqual(try Data(contentsOf: skillURL), newerSkill)
    }

    func test_anExtensionOnlyNewerBuildDoesNotReadAnUnreadableRetiredSkillLink() throws {
        let newer = setup(with: BundledAgentFiles([Data("extension v3\n".utf8)], build: 30))
        _ = try newer.install()
        let target = root.appendingPathComponent("unreadable-skill")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: skillURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: skillURL, withDestinationURL: target)

        XCTAssertEqual(try setup.state(), .newer)
    }

    func test_anExtensionANewerBuildInstalledIsLeftAlone() throws {
        let newer = setup(with: BundledAgentFiles([Data("extension v3\n".utf8)], build: 30))
        _ = try newer.install()

        XCTAssertEqual(try setup.state(), .newer)
        try write(Data("extension v3\nmy own line\n".utf8), to: extensionURL)
        XCTAssertEqual(try setup.state(), .edited)
    }

    func test_aDanglingExtensionLinkRequiresConfirmationBeforeRepair() throws {
        try installPriorPair()
        try FileManager.default.removeItem(at: extensionURL)
        try FileManager.default.createSymbolicLink(
            at: extensionURL, withDestinationURL: root.appendingPathComponent("missing-extension"))

        XCTAssertEqual(try setup.startupState(preservingLinks: true), .edited)
    }

    func test_aMissingExtensionBesideAStampedShippedSkillIsRepaired() throws {
        try installPriorPair()
        try FileManager.default.removeItem(at: extensionURL)

        XCTAssertEqual(try setup.startupState(preservingLinks: true), .outdated)
        XCTAssertEqual(
            try setup.install(),
            [
                "Installed the Pi extension at \(extensionURL.path)",
                "Removed the zen skill from \(skillURL.path)",
            ])
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_aSkillOfTheUsersOwnReadsAsNotInstalledAtStartup() throws {
        try write(Data("my own skill\n".utf8), to: skillURL)

        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.startupState(), .notInstalled)
        XCTAssertEqual(try setup.remove(), [])
        XCTAssertTrue(exists(skillURL))
    }

    func test_removeDeletesTheExtensionAndAnUntouchedOldSkill() throws {
        try installPriorPair()
        let neighbor = root.appendingPathComponent("extensions/mine.ts")
        try write(Data("mine".utf8), to: neighbor)

        XCTAssertEqual(try setup.remove().count, 2)

        for url in [skillURL, extensionURL, stampURL] { XCTAssertFalse(exists(url), url.path) }
        XCTAssertTrue(exists(neighbor))
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.remove(), [])
    }

    func test_removeKeepsAnEditedOldSkill() throws {
        try installPriorPair()
        try write(Data("my own skill\n".utf8), to: skillURL)

        XCTAssertEqual(try setup.remove(), ["Removed the Pi extension from \(extensionURL.path)"])
        XCTAssertTrue(exists(skillURL))
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.startupState(), .notInstalled)
    }

    func test_configRootFollowsPiCodingAgentDirThenHome() {
        XCTAssertEqual(
            ManagedAgent.pi.configRoot(environment: ["PI_CODING_AGENT_DIR": "/tmp/p", "HOME": "/Users/me"]).path,
            "/tmp/p")
        XCTAssertEqual(ManagedAgent.pi.configRoot(environment: ["HOME": "/Users/me"]).path, "/Users/me/.pi/agent")
    }
}
