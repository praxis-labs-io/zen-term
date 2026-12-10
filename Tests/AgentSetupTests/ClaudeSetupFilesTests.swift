import XCTest

@testable import AgentSetup

final class ClaudeSetupFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeApp() throws -> URL {
        let contents = root.appendingPathComponent("ZenTerm.app/Contents")
        let claude = contents.appendingPathComponent("Resources/\(ClaudeSetupFiles.bundleName).bundle/Claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: claude.appendingPathComponent("SKILL.md"))
        try Data("hook".utf8).write(to: claude.appendingPathComponent(ClaudeSetup.hookFileName))
        try Data("aaa\nbbb\n".utf8).write(to: claude.appendingPathComponent(ClaudeSetupFiles.shippedDigestsFileName))
        try Data(
            #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleVersion</key>"#
                .appending("<string>412</string></dict></plist>").utf8
        ).write(to: contents.appendingPathComponent("Info.plist"))
        let macOS = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let zen = macOS.appendingPathComponent("zen")
        FileManager.default.createFile(atPath: zen.path, contents: Data())
        return zen
    }

    private var buildFolder: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
    }

    private var shipped: ClaudeSetupFiles? {
        ClaudeSetupFiles.bundled(beside: buildFolder.appendingPathComponent("zen"))
    }

    func test_readsTheFilesInTheAppsResources() throws {
        let files = ClaudeSetupFiles.bundled(beside: try makeApp())

        XCTAssertEqual(
            files,
            ClaudeSetupFiles(
                skill: Data("skill".utf8), hook: Data("hook".utf8), shippedDigests: ["aaa", "bbb"], build: 412))
    }

    func test_readsThemThroughASymlinkToZen() throws {
        let zen = try makeApp()
        let link = root.appendingPathComponent("bin/zen")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zen)

        XCTAssertNotNil(ClaudeSetupFiles.bundled(beside: link))
    }

    func test_nothingBesideABareBinary() {
        XCTAssertNil(ClaudeSetupFiles.bundled(beside: root.appendingPathComponent("zen")))
    }

    func test_aBuildFromSourceReadsTheBundleBesideIt() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertTrue(String(decoding: files.skill, as: UTF8.self).hasPrefix("---\nname: zen\n"))
        XCTAssertTrue(String(decoding: files.hook, as: UTF8.self).hasPrefix("#!/bin/bash\n"))
    }

    func test_theShippedListNamesTheSkillAndHookThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)

        for (name, data) in [("SKILL.md", files.skill), (ClaudeSetup.hookFileName, files.hook)] {
            let digest = ClaudeSetupFiles.digest(of: data)
            XCTAssertTrue(
                files.isShipped(data),
                "\(name) changed. Add the line \(digest) to Sources/AgentSetup/Claude/"
                    + "\(ClaudeSetupFiles.shippedDigestsFileName), so the next build can replace this copy.")
        }
    }

    func test_theVersionChangesWithEitherFile() {
        let base = ClaudeSetupFiles(skill: Data("skill".utf8), hook: Data("hook".utf8))

        XCTAssertEqual(
            base.version, ClaudeSetupFiles(skill: base.skill, hook: base.hook, shippedDigests: ["x"]).version)
        XCTAssertNotEqual(base.version, ClaudeSetupFiles(skill: Data("skill2".utf8), hook: base.hook).version)
        XCTAssertNotEqual(base.version, ClaudeSetupFiles(skill: base.skill, hook: Data("hook2".utf8)).version)
    }

    func test_shippedCopyHasNoEmDashes() throws {
        let files = try XCTUnwrap(shipped)

        for data in [files.skill, files.hook] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\u{2014}"))
        }
    }

    func test_shippedHookSaysNothingOutsideAPane() throws {
        let (status, output) = try runShippedHook(environment: try zenContextEnvironment(answering: "context"))

        XCTAssertEqual(status, 0)
        XCTAssertTrue(output.isEmpty)
    }

    func test_shippedHookPrintsZensContext_inAPaneWithNoAppSocket() throws {
        var environment = try zenContextEnvironment(answering: "This session runs in ZenTerm pane t7.")
        environment["HC_TERMINAL_ID"] = "t7"

        for start in ["startup", "clear", "resume", "compact"] {
            let (status, output) = try runShippedHook(environment: environment, start: start)

            XCTAssertEqual(status, 0)
            XCTAssertEqual(output, "This session runs in ZenTerm pane t7.\n", start)
        }
    }

    func test_shippedHookSaysNothingWhenZenHasNoContext() throws {
        var environment = try zenContextEnvironment(answering: nil)
        environment["HC_TERMINAL_ID"] = "t7"

        let (status, output) = try runShippedHook(environment: environment)

        XCTAssertEqual(status, 0)
        XCTAssertTrue(output.isEmpty)
    }

    func test_shippedHookReadsNoJSON() throws {
        let hook = String(decoding: try XCTUnwrap(shipped).hook, as: UTF8.self)

        XCTAssertFalse(hook.contains("plutil"))
        XCTAssertFalse(hook.contains("ZEN_CONTROL_SOCK"))
    }

    // A stub `zen` that answers `context --agent claude` with `context`, or fails it when nil.
    private func zenContextEnvironment(answering context: String?) throws -> [String: String] {
        let bin = root.appendingPathComponent("stub-bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let reply = root.appendingPathComponent("context.txt")
        try Data((context ?? "").utf8).write(to: reply)
        let answer = context == nil ? "exit 1" : "cat '\(reply.path)'"
        let script = """
            #!/bin/bash
            case "$*" in
              "context --agent claude") \(answer) ;;
              *) exit 1 ;;
            esac
            """
        let zen = bin.appendingPathComponent("zen")
        try Data(script.utf8).write(to: zen)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zen.path)
        return ["PATH": "\(bin.path):/usr/bin:/bin"]
    }

    // `start` is the SessionStart `source` Claude Code sends on stdin.
    private func runShippedHook(environment: [String: String], start: String = "startup") throws -> (Int32, String) {
        let files = try XCTUnwrap(shipped)
        let script = root.appendingPathComponent(ClaudeSetup.hookFileName)
        try files.hook.write(to: script)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        let input = Pipe()
        process.standardInput = input

        try process.run()
        input.fileHandleForWriting.write(Data(#"{"session_id":"s1","source":"\#(start)"}"#.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
