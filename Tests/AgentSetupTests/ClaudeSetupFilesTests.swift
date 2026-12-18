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
        let claude = contents.appendingPathComponent("Resources/\(BundledAgentFiles.bundleName).bundle/Claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let shared = claude.deletingLastPathComponent().appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: shared.appendingPathComponent("SKILL.md"))
        try Data("hook".utf8).write(to: claude.appendingPathComponent("zenterm-context.sh"))
        try Data("aaa\nbbb\n".utf8).write(to: claude.appendingPathComponent(BundledAgentFiles.shippedDigestsFileName))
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

    private var shipped: BundledAgentFiles? {
        BundledAgentFiles.bundled(for: .claude, beside: buildFolder.appendingPathComponent("zen"))
    }

    func test_readsTheFilesInTheAppsResources() throws {
        let files = BundledAgentFiles.bundled(for: .claude, beside: try makeApp())

        XCTAssertEqual(
            files,
            BundledAgentFiles([Data("skill".utf8), Data("hook".utf8)], shippedDigests: ["aaa", "bbb"], build: 412))
    }

    func test_readsThemThroughASymlinkToZen() throws {
        let zen = try makeApp()
        let link = root.appendingPathComponent("bin/zen")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zen)

        XCTAssertNotNil(BundledAgentFiles.bundled(for: .claude, beside: link))
    }

    func test_nothingBesideABareBinary() {
        XCTAssertNil(BundledAgentFiles.bundled(for: .claude, beside: root.appendingPathComponent("zen")))
    }

    func test_aBuildFromSourceReadsTheBundleBesideIt() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertTrue(String(decoding: files.contents[0], as: UTF8.self).hasPrefix("---\nname: zen\n"))
        XCTAssertTrue(String(decoding: files.contents[1], as: UTF8.self).hasPrefix("#!/bin/bash\n"))
    }

    func test_theShippedListNamesTheSkillAndHookThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)

        for (name, data) in [("SKILL.md", files.contents[0]), ("zenterm-context.sh", files.contents[1])] {
            let digest = BundledAgentFiles.digest(of: data)
            XCTAssertTrue(
                files.isShipped(data),
                "\(name) changed. Add the line \(digest) to Sources/AgentSetup/Claude/"
                    + "\(BundledAgentFiles.shippedDigestsFileName), so the next build can replace this copy.")
        }
    }

    func test_theVersionChangesWithEitherFile() {
        let base = BundledAgentFiles([Data("skill".utf8), Data("hook".utf8)])

        XCTAssertEqual(
            base.version, BundledAgentFiles([base.contents[0], base.contents[1]], shippedDigests: ["x"]).version)
        XCTAssertNotEqual(base.version, BundledAgentFiles([Data("skill2".utf8), base.contents[1]]).version)
        XCTAssertNotEqual(base.version, BundledAgentFiles([base.contents[0], Data("hook2".utf8)]).version)
    }

    func test_shippedCopyHasNoEmDashes() throws {
        let files = try XCTUnwrap(shipped)

        for data in [files.contents[0], files.contents[1]] {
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
        let hook = String(decoding: try XCTUnwrap(shipped).contents[1], as: UTF8.self)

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
        let script = root.appendingPathComponent("zenterm-context.sh")
        try files.contents[1].write(to: script)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        let inputURL = root.appendingPathComponent("session-start.json")
        try Data(#"{"session_id":"s1","source":"\#(start)"}"#.utf8).write(to: inputURL)
        let input = try FileHandle(forReadingFrom: inputURL)
        defer { try? input.close() }
        process.standardInput = input

        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
