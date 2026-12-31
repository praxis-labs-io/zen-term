import XCTest

@testable import AgentSetup

final class InstallIfMissingTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("zt-missing-\(UUID().uuidString)")
    private let files = BundledAgentFiles(
        ["skill v2\n", "hook v2\n", "prompt v2\n", "lesson\n"].map { Data($0.utf8) },
        shippedDigests: Set(
            ["skill v1\n", "hook v1\n", "prompt v1\n"].map { BundledAgentFiles.digest(of: Data($0.utf8)) }), build: 20)

    private var setup: AgentSetup { setup(with: files) }
    private var skillURL: URL { root.appendingPathComponent("skills/zen/SKILL.md") }
    private var hookURL: URL { root.appendingPathComponent("hooks/zenterm-context.sh") }
    private var settingsURL: URL { root.appendingPathComponent("settings.json") }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func setup(with files: BundledAgentFiles) -> AgentSetup {
        AgentSetup(.claude, files: files, environment: ["CLAUDE_CONFIG_DIR": root.path])
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func contents() throws -> [String: Data] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        return Dictionary(
            uniqueKeysWithValues: paths.compactMap { path in
                FileManager.default.contents(atPath: root.appendingPathComponent(path).path).map { (path, $0) }
            })
    }

    func test_installsWhenNothingIsSetUp() throws {
        XCTAssertEqual(try setup.installIfMissing(), .current)
        XCTAssertEqual(try setup.state(), .current)
    }

    func test_finishesAnInstallThatStoppedPartway() throws {
        let hooks = hookURL.deletingLastPathComponent().path
        try FileManager.default.createDirectory(atPath: hooks, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: hooks)
        XCTAssertThrowsError(try setup.installIfMissing())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hooks)
        XCTAssertEqual(try Data(contentsOf: skillURL), files.contents[0])
        XCTAssertEqual(try setup.installIfMissing(), .edited)
        XCTAssertEqual(try setup.installIfMissing(resuming: true), .current)
    }

    func test_aRetryWritesTheStampAFailedInstallLeftOut() throws {
        let stamp = hookURL.deletingLastPathComponent().appendingPathComponent("zenterm-context.build")
        try FileManager.default.createDirectory(at: stamp, withIntermediateDirectories: true)
        XCTAssertThrowsError(try setup.installIfMissing())
        XCTAssertEqual(try setup.state(), .current)
        try FileManager.default.removeItem(at: stamp)
        XCTAssertEqual(try setup.installIfMissing(), .current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stamp.path))
        XCTAssertEqual(try setup.installIfMissing(resuming: true), .current)
        let olderBuildsOwn = BundledAgentFiles.version(of: Array(files.contents.prefix(2)))
        XCTAssertEqual(try String(contentsOf: stamp, encoding: .utf8), "20 \(olderBuildsOwn)\n")
    }

    func test_leavesAnEditedFileInAnUnfinishedInstall() throws {
        try write("my skill", to: skillURL)
        let before = try contents()
        XCTAssertEqual(try setup.installIfMissing(resuming: true), .edited)
        XCTAssertEqual(try contents(), before)
    }

    func test_leavesEveryExistingSetupAsItIs() throws {
        let older = BundledAgentFiles(
            ["skill v1\n", "hook v1\n", "prompt v1\n", "lesson\n"].map { Data($0.utf8) }, build: 10)
        let newer = BundledAgentFiles(
            ["skill v3\n", "hook v3\n", "prompt v3\n", "lesson\n"].map { Data($0.utf8) }, build: 30)
        for (installed, expected) in [(older, AgentSetupState.outdated), (newer, .newer), (files, .current)] {
            try? FileManager.default.removeItem(at: root)
            _ = try setup(with: installed).install()
            let before = try contents()
            for resuming in [false, true] {
                XCTAssertEqual(try setup.installIfMissing(resuming: resuming), expected)
                XCTAssertEqual(try contents(), before)
            }
        }
        try FileManager.default.removeItem(at: hookURL)
        let withoutHook = try contents()
        XCTAssertEqual(try setup.installIfMissing(resuming: true), .edited)
        XCTAssertEqual(try contents(), withoutHook)
    }

    func test_malformedSettingsRefuseBeforeAnythingIsWritten() throws {
        try write("{ nope", to: settingsURL)
        let before = try contents()
        XCTAssertThrowsError(try setup.installIfMissing())
        XCTAssertEqual(try contents(), before)
    }
}
