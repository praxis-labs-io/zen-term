import XCTest

@testable import AgentSetup

final class AgySetupTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("agy-setup-\(UUID())")
    private let paths = [
        "shipped-digests.txt", "skills/zen/SKILL.md", "hooks/zenterm-agy-context.sh", "hooks.json", "plugin.json",
        "skills/zen-learn/SKILL.md",
    ]

    private var environment: [String: String] { ["HOME": home.path] }
    private var root: URL { home.appendingPathComponent(".gemini/config/plugins/zen") }
    private var shipped: BundledAgentFiles? {
        let zen = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("zen")
        return BundledAgentFiles.bundled(for: .agy, beside: zen)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
        try super.tearDownWithError()
    }

    func test_installsTheBundledPluginAndRemovesItsDirectory() throws {
        let files = try XCTUnwrap(shipped)
        let setup = AgentSetup(.agy, files: files, environment: environment)
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.install().count, paths.count)
        for (path, contents) in zip(paths, files.contents) {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), contents, path)
            if path != "shipped-digests.txt" {
                XCTAssertTrue(files.isShipped(contents, at: path), path)
            }
        }
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: files.contents[4]) as? [String: String])
        XCTAssertEqual(manifest["name"], "zen")
        XCTAssertNotNil(manifest["version"])
        XCTAssertEqual(try setup.state(), .current)
        XCTAssertTrue(try setup.install().isEmpty)
        XCTAssertEqual(try setup.remove().count, paths.count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func test_updatesRecognizedOlderFilesAndProtectsNewerBuilds() throws {
        let older = try XCTUnwrap(shipped)
        let updated = Data("updated skill".utf8)
        let updatedList = Data("updated digests".utf8)
        let versionOne = BundledAgentFiles(older.contents, build: 10)
        let versionTwo = BundledAgentFiles(
            [updatedList, updated] + older.contents.dropFirst(2),
            shippedDigests: older.shippedDigests, build: 20)
        let first = AgentSetup(.agy, files: versionOne, environment: environment)
        let second = AgentSetup(.agy, files: versionTwo, environment: environment)

        _ = try first.install()
        XCTAssertEqual(try second.startupState(), .outdated)
        XCTAssertEqual(try second.install().count, 2)
        XCTAssertEqual(try second.state(), .current)
        XCTAssertEqual(try first.state(), .newer)
        XCTAssertThrowsError(try first.install()) { error in
            XCTAssertTrue(String(describing: error).contains("newer ZenTerm"))
        }
        let skill = root.appendingPathComponent("skills/zen/SKILL.md")
        XCTAssertEqual(try Data(contentsOf: skill), updated)
        try Data("local skill".utf8).write(to: skill)
        XCTAssertEqual(try first.state(), .edited)
        try FileManager.default.removeItem(at: skill)
        XCTAssertEqual(try first.state(), .newer)
        XCTAssertThrowsError(try first.install())
        XCTAssertEqual(try first.remove().count, paths.count - 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func test_repairsAnOlderPluginAfterTheEditedFileIsMovedAside() throws {
        let older = try XCTUnwrap(shipped)
        let first = AgentSetup(.agy, files: older, environment: environment)
        _ = try first.install()
        let updated = BundledAgentFiles(
            [Data("updated digest list".utf8), Data("updated skill".utf8)] + older.contents.dropFirst(2))
        let second = AgentSetup(.agy, files: updated, environment: environment)
        let skill = root.appendingPathComponent("skills/zen/SKILL.md")
        try Data("local skill".utf8).write(to: skill)
        XCTAssertEqual(try second.startupState(), .edited)
        XCTAssertThrowsError(try second.install())

        try FileManager.default.moveItem(at: skill, to: home.appendingPathComponent("edited-skill.md"))
        XCTAssertEqual(try second.install().count, 2)
        XCTAssertEqual(try second.state(), .current)
    }

    func test_installRefusesEditsAndRemovePreservesThemAndUnownedFiles() throws {
        let files = try XCTUnwrap(shipped)
        let setup = AgentSetup(
            .agy, files: BundledAgentFiles(files.contents, shippedDigests: files.shippedDigests, build: 10),
            environment: environment)
        _ = try setup.install()
        let edited = root.appendingPathComponent("hooks.json")
        let editedList = root.appendingPathComponent("shipped-digests.txt")
        let extra = root.appendingPathComponent("hooks/user-hook.sh")
        let local = Data("local contents".utf8)
        let misplacedManifest = files.contents[4]
        try misplacedManifest.write(to: edited)
        XCTAssertEqual(try setup.state(), .edited)
        XCTAssertThrowsError(try setup.install())
        try local.write(to: editedList)
        try local.write(to: extra)

        XCTAssertEqual(try setup.state(), .edited)
        XCTAssertThrowsError(try setup.install())
        XCTAssertEqual(try setup.remove().count, paths.count - 2)
        XCTAssertEqual(try Data(contentsOf: edited), misplacedManifest)
        XCTAssertEqual(try Data(contentsOf: editedList), local)
        XCTAssertEqual(try Data(contentsOf: extra), local)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("zenterm.build").path))
        XCTAssertEqual(try setup.state(), .notInstalled)
        XCTAssertEqual(try setup.startupState(), .edited)
    }

    func test_unknownPluginAndStampStayInPlace() throws {
        let files = try XCTUnwrap(shipped)
        let setup = AgentSetup(.agy, files: files, environment: environment)
        let manifest = root.appendingPathComponent("plugin.json")
        let stamp = root.appendingPathComponent("zenterm.build")
        let local = Data("user's contents".utf8)
        let unmarkedStamp = Data("99 \(files.version)\n".utf8)
        let malformedStamp = Data("ZenTerm Antigravity\n99\ninvalid digest entry\n".utf8)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for contents in [unmarkedStamp, malformedStamp] {
            try contents.write(to: stamp)
            XCTAssertEqual(try setup.startupState(), .edited)
            XCTAssertThrowsError(try setup.install())
            try local.write(to: manifest)
            XCTAssertEqual(try setup.remove(), ["Kept the local file at \(stamp.path)"])
            XCTAssertEqual(try Data(contentsOf: manifest), local)
            XCTAssertEqual(try Data(contentsOf: stamp), contents)
        }
    }
}
