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
        let pi = contents.appendingPathComponent("Resources/\(PiSetupFiles.bundleName).bundle/Pi")
        try FileManager.default.createDirectory(at: pi, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: pi.appendingPathComponent("SKILL.md"))
        try Data("extension".utf8).write(to: pi.appendingPathComponent(PiSetup.extensionFileName))
        try Data("aaa\nbbb\n".utf8).write(to: pi.appendingPathComponent(PiSetupFiles.shippedDigestsFileName))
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

    private var shipped: PiSetupFiles? {
        PiSetupFiles.bundled(beside: buildFolder.appendingPathComponent("zen"))
    }

    private func runExtension(environment: [String: String]) throws -> [String: String] {
        let extensionFile = root.appendingPathComponent("zenterm.mjs")
        try XCTUnwrap(shipped).extensionFile.write(to: extensionFile)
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
              *hello*) [ "$ZEN_TEST_HELLO_FAIL" = 1 ] && exit 1; echo '{}' ;;
              *"pane get"*) printf '%s' "$ZEN_TEST_PANE_JSON" ;;
              *) exit 1 ;;
            esac
            """.utf8
        ).write(to: zen)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zen.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", harness.path, extensionFile.path]
        var processEnvironment = ProcessInfo.processInfo.environment
        processEnvironment["ZEN_CONTROL_SOCK"] = nil
        processEnvironment["ZEN_PANE"] = nil
        processEnvironment["ZEN_TEST_HELLO_FAIL"] = nil
        processEnvironment["ZEN_TEST_PANE_JSON"] = nil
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
            PiSetupFiles.bundled(beside: try makeApp()),
            PiSetupFiles(
                skill: Data("skill".utf8), extensionFile: Data("extension".utf8),
                shippedDigests: ["aaa", "bbb"], build: 412))
    }

    func test_readsThemThroughASymlinkToZen() throws {
        let zen = try makeApp()
        let link = root.appendingPathComponent("bin/zen")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zen)

        XCTAssertNotNil(PiSetupFiles.bundled(beside: link))
    }

    func test_aBuildFromSourceReadsTheBundleBesideIt() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertTrue(String(decoding: files.skill, as: UTF8.self).hasPrefix("---\nname: zen\n"))
        XCTAssertTrue(String(decoding: files.extensionFile, as: UTF8.self).contains("before_agent_start"))
    }

    func test_theShippedListNamesTheSkillAndExtensionThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)

        for (name, data) in [("SKILL.md", files.skill), (PiSetup.extensionFileName, files.extensionFile)] {
            let digest = PiSetupFiles.digest(of: data)
            XCTAssertTrue(
                files.isShipped(data),
                "\(name) changed. Add the line \(digest) to Sources/AgentSetup/Pi/"
                    + "\(PiSetupFiles.shippedDigestsFileName), so the next build can replace this copy.")
        }
    }

    func test_theExtensionSaysNothingOutsideZenTerm() throws {
        XCTAssertTrue(try runExtension(environment: [:]).isEmpty)
    }

    func test_theExtensionInjectsThePaneAndFirstAction() throws {
        let sections = try runExtension(
            environment: ["ZEN_CONTROL_SOCK": "/tmp/zen.sock", "ZEN_PANE": "34", "ZEN_TEST_PANE_JSON": "{}"])
        let context = try XCTUnwrap(sections["zenterm"])

        XCTAssertTrue(context.contains("ZenTerm pane 34 (`$ZEN_PANE`)"))
        XCTAssertTrue(context.contains("load the `zen` skill"))
        XCTAssertTrue(context.contains("zen list --pretty"))
        XCTAssertFalse(context.contains("You are helper"))
    }

    func test_theExtensionNamesAHelpersParent() throws {
        let sections = try runExtension(
            environment: [
                "ZEN_CONTROL_SOCK": "/tmp/zen.sock", "ZEN_PANE": "34",
                "ZEN_TEST_PANE_JSON": #"{"name":"review","parent":31}"#,
            ])
        let context = try XCTUnwrap(sections["zenterm"])

        XCTAssertTrue(context.contains("You are helper `review`, started by pane 31."))
        XCTAssertTrue(context.contains("zen pane send --pane 31 --enter"))
    }

    func test_theExtensionSaysNothingWhenZenTermCannotBeReached() throws {
        let sections = try runExtension(
            environment: [
                "ZEN_CONTROL_SOCK": "/tmp/zen.sock", "ZEN_PANE": "34", "ZEN_TEST_HELLO_FAIL": "1",
            ])

        XCTAssertTrue(sections.isEmpty)
    }

    func test_shippedCopiesHaveNoEmDashes() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertFalse(String(decoding: files.skill, as: UTF8.self).contains("\u{2014}"))
        XCTAssertFalse(String(decoding: files.extensionFile, as: UTF8.self).contains("\u{2014}"))
    }
}
