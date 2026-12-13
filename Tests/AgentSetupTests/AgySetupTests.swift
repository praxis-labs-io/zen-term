import XCTest

@testable import AgentSetup

final class AgySetupTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("agy-setup-\(UUID())")
    private let paths = [
        "skills/zen/SKILL.md", "hooks/zenterm-agy-context.sh", "hooks.json", "shipped-digests.txt", "plugin.json",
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
                XCTAssertTrue(files.isShipped(contents), path)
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
        let versionOne = BundledAgentFiles(older.contents, build: 10)
        let versionTwo = BundledAgentFiles(
            [updated] + older.contents.dropFirst(),
            shippedDigests: older.shippedDigests, build: 20)
        let first = AgentSetup(.agy, files: versionOne, environment: environment)
        let second = AgentSetup(.agy, files: versionTwo, environment: environment)

        _ = try first.install()
        XCTAssertEqual(try second.startupState(), .outdated)
        XCTAssertEqual(try second.install().count, 1)
        XCTAssertEqual(try second.state(), .current)
        XCTAssertEqual(try first.state(), .newer)
        XCTAssertThrowsError(try first.install()) { error in
            XCTAssertTrue(String(describing: error).contains("newer ZenTerm"))
        }
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(paths[0])), updated)
        XCTAssertEqual(try first.remove().count, paths.count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func test_installRefusesEditsAndRemovePreservesThemAndUnownedFiles() throws {
        let files = try XCTUnwrap(shipped)
        let setup = AgentSetup(
            .agy, files: BundledAgentFiles(files.contents, shippedDigests: files.shippedDigests, build: 10),
            environment: environment)
        _ = try setup.install()
        let edited = root.appendingPathComponent("hooks.json")
        let extra = root.appendingPathComponent("hooks/user-hook.sh")
        let local = Data("local contents".utf8)
        try local.write(to: edited)
        try local.write(to: extra)

        XCTAssertEqual(try setup.state(), .edited)
        XCTAssertThrowsError(try setup.install())
        XCTAssertEqual(try setup.remove().count, paths.count - 1)
        XCTAssertEqual(try Data(contentsOf: edited), local)
        XCTAssertEqual(try Data(contentsOf: extra), local)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("zenterm.build").path))
    }

    func test_unknownPluginAndStampStayInPlace() throws {
        let files = try XCTUnwrap(shipped)
        let setup = AgentSetup(.agy, files: files, environment: environment)
        let manifest = root.appendingPathComponent("plugin.json")
        let stamp = root.appendingPathComponent("zenterm.build")
        let local = Data("user's contents".utf8)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try local.write(to: stamp)
        XCTAssertEqual(try setup.startupState(), .edited)
        XCTAssertThrowsError(try setup.install())
        try local.write(to: manifest)
        XCTAssertTrue(try setup.remove().isEmpty)
        XCTAssertEqual(try Data(contentsOf: manifest), local)
        XCTAssertEqual(try Data(contentsOf: stamp), local)
    }
}
