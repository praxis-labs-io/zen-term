import XCTest

@testable import AgentSetup

final class PiSetupTests: XCTestCase {
    private var root: URL!
    private let files = BundledAgentFiles([Data("skill v1\n".utf8), Data("extension v1\n".utf8)])

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-pi-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var setup: AgentSetup { AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path]) }

    private var skillURL: URL { root.appendingPathComponent("skills/zen/SKILL.md") }
    private var extensionURL: URL { root.appendingPathComponent("extensions/zenterm.js") }

    private func newer(skill: Data? = nil, extensionFile: Data? = nil) -> AgentSetup {
        let shipped = Set(files.contents.map(BundledAgentFiles.digest(of:)))
        return AgentSetup(
            .pi,
            files: BundledAgentFiles(
                [skill ?? files.contents[0], extensionFile ?? files.contents[1]],
                shippedDigests: shipped), environment: ["PI_CODING_AGENT_DIR": root.path])
    }

    func test_installIntoAnEmptyConfigWritesBothFiles() throws {
        XCTAssertEqual(try setup.install().count, 2)
        XCTAssertEqual(try Data(contentsOf: skillURL), files.contents[0])
        XCTAssertEqual(try Data(contentsOf: extensionURL), files.contents[1])
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_aRerunChangesNothing() throws {
        _ = try setup.install()
        let skillModified = try FileManager.default.attributesOfItem(atPath: skillURL.path)[.modificationDate]
        let extensionModified = try FileManager.default.attributesOfItem(atPath: extensionURL.path)[
            .modificationDate]

        XCTAssertEqual(try setup.install(), [])
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: skillURL.path)[.modificationDate] as? Date,
            skillModified as? Date)
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: extensionURL.path)[.modificationDate] as? Date,
            extensionModified as? Date)
    }

    func test_newBundledFilesUpdateOnlyWhatChanged() throws {
        _ = try setup.install()
        let newer = newer(skill: Data("skill v2\n".utf8))

        XCTAssertEqual(try newer.state(), .outdated)
        XCTAssertEqual(try newer.install(), ["Updated the zen skill at \(skillURL.path)"])
        XCTAssertEqual(try newer.state(), .current)
    }

    func test_anUnshippedEditReadsAsEdited() throws {
        _ = try setup.install()
        try Data("my own skill\n".utf8).write(to: skillURL)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .edited)
    }

    func test_aMissingPartReadsAsEdited() throws {
        _ = try setup.install()
        try FileManager.default.removeItem(at: extensionURL)

        XCTAssertEqual(try newer(skill: Data("skill v2\n".utf8)).state(), .edited)
    }

    private func build(_ number: Int, skill: String) -> AgentSetup {
        AgentSetup(
            .pi, files: BundledAgentFiles([Data(skill.utf8), Data("extension v1\n".utf8)], build: number),
            environment: ["PI_CODING_AGENT_DIR": root.path])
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

    func test_removeDeletesOnlyItsFiles() throws {
        _ = try setup.install()
        let neighbor = root.appendingPathComponent("extensions/mine.ts")
        try Data("mine".utf8).write(to: neighbor)

        XCTAssertEqual(try setup.remove().count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: skillURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extensionURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: neighbor.path))
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.remove(), [])
    }

    func test_configRootFollowsPiCodingAgentDirThenHome() {
        XCTAssertEqual(
            ManagedAgent.pi.configRoot(environment: ["PI_CODING_AGENT_DIR": "/tmp/p", "HOME": "/Users/me"]).path,
            "/tmp/p")
        XCTAssertEqual(ManagedAgent.pi.configRoot(environment: ["HOME": "/Users/me"]).path, "/Users/me/.pi/agent")
    }
}
