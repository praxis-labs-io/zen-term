import XCTest

@testable import AgentSetup

final class PiSetupFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-pi-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeApp() throws -> URL {
        let contents = root.appendingPathComponent("ZenTerm.app/Contents")
        let pi = contents.appendingPathComponent("Resources/\(BundledAgentFiles.bundleName).bundle/Pi")
        try FileManager.default.createDirectory(at: pi, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: pi.appendingPathComponent("SKILL.md"))
        try Data("extension".utf8).write(to: pi.appendingPathComponent("zenterm.js"))
        try Data("aaa\nbbb\n".utf8).write(to: pi.appendingPathComponent(BundledAgentFiles.shippedDigestsFileName))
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
        BundledAgentFiles.bundled(for: .pi, beside: buildFolder.appendingPathComponent("zen"))
    }

    private func runExtension(environment: [String: String]) throws -> [String: String] {
        let extensionFile = root.appendingPathComponent("zenterm.mjs")
        try XCTUnwrap(shipped).contents[1].write(to: extensionFile)
        let harness = root.appendingPathComponent("harness.mjs")
        try Data(
            """
            import { pathToFileURL } from "node:url";
            const handlers = new Map();
            const pi = { on(name, handler) { handlers.set(name, handler); } };
            const module = await import(pathToFileURL(process.argv[2]).href);
            module.default(pi);
            await handlers.get("session_start")({}, {});
            const event = { systemPromptOptions: { sections: {} } };
            await handlers.get("before_agent_start")(event, {});
            console.log(JSON.stringify(event.systemPromptOptions.sections));
            """.utf8
        ).write(to: harness)
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let zen = bin.appendingPathComponent("zen")
        try Data(
            """
            #!/bin/bash
            case "$*" in
              "context --agent pi") [ -n "$ZEN_TEST_CONTEXT" ] || exit 1; printf '%s\n' "$ZEN_TEST_CONTEXT" ;;
              *) exit 1 ;;
            esac
            """.utf8
        ).write(to: zen)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zen.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", harness.path, extensionFile.path]
        var processEnvironment = ProcessInfo.processInfo.environment
        processEnvironment["HC_TERMINAL_ID"] = nil
        processEnvironment["ZEN_TEST_CONTEXT"] = nil
        processEnvironment.merge(environment) { _, new in new }
        processEnvironment["PATH"] = "\(bin.path):\(processEnvironment["PATH"] ?? "/usr/bin:/bin")"
        process.environment = processEnvironment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            throw XCTSkip("Node is needed to execute the shipped Pi extension: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, errorText)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    }

    func test_readsTheFilesInTheAppsResources() throws {
        XCTAssertEqual(
            BundledAgentFiles.bundled(for: .pi, beside: try makeApp()),
            BundledAgentFiles(
                [Data("skill".utf8), Data("extension".utf8)],
                shippedDigests: ["aaa", "bbb"], build: 412))
    }

    func test_readsThemThroughASymlinkToZen() throws {
        let zen = try makeApp()
        let link = root.appendingPathComponent("bin/zen")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zen)

        XCTAssertNotNil(BundledAgentFiles.bundled(for: .pi, beside: link))
    }

    func test_aBuildFromSourceReadsTheBundleBesideIt() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertTrue(String(decoding: files.contents[0], as: UTF8.self).hasPrefix("---\nname: zen\n"))
        XCTAssertTrue(String(decoding: files.contents[1], as: UTF8.self).contains("before_agent_start"))
    }

    func test_theShippedListNamesTheSkillAndExtensionThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)

        for (name, data) in [("SKILL.md", files.contents[0]), ("zenterm.js", files.contents[1])] {
            let digest = BundledAgentFiles.digest(of: data)
            XCTAssertTrue(
                files.isShipped(data),
                "\(name) changed. Add the line \(digest) to Sources/AgentSetup/Pi/"
                    + "\(BundledAgentFiles.shippedDigestsFileName), so the next build can replace this copy.")
        }
    }

    func test_theExtensionSaysNothingOutsideAPane() throws {
        XCTAssertTrue(try runExtension(environment: ["ZEN_TEST_CONTEXT": "context"]).isEmpty)
    }

    func test_theExtensionInjectsZensContext_inAPaneWithNoAppSocket() throws {
        let sections = try runExtension(
            environment: ["HC_TERMINAL_ID": "t7", "ZEN_TEST_CONTEXT": "This session runs in ZenTerm pane t7."])

        XCTAssertEqual(sections["zenterm"], "This session runs in ZenTerm pane t7.")
    }

    func test_theExtensionSaysNothingWhenZenHasNoContext() throws {
        XCTAssertTrue(try runExtension(environment: ["HC_TERMINAL_ID": "t7"]).isEmpty)
    }

    func test_theExtensionReadsNoPaneJSON() throws {
        let extensionFile = String(decoding: try XCTUnwrap(shipped).contents[1], as: UTF8.self)

        XCTAssertFalse(extensionFile.contains("JSON.parse"))
        XCTAssertFalse(extensionFile.contains("ZEN_CONTROL_SOCK"))
    }

    func test_shippedCopiesHaveNoEmDashes() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertFalse(String(decoding: files.contents[0], as: UTF8.self).contains("\u{2014}"))
        XCTAssertFalse(String(decoding: files.contents[1], as: UTF8.self).contains("\u{2014}"))
    }
}
