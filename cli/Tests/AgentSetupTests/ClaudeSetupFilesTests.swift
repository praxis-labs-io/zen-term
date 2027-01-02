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
        let lesson = shared.appendingPathComponent("zen-start")
        try FileManager.default.createDirectory(at: lesson, withIntermediateDirectories: true)
        try Data("lesson".utf8).write(to: lesson.appendingPathComponent("SKILL.md"))
        try Data("hook".utf8).write(to: claude.appendingPathComponent("zenterm-context.sh"))
        try Data("prompt".utf8).write(to: claude.appendingPathComponent("zenterm-prompt.sh"))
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
            BundledAgentFiles(
                ["skill", "hook", "prompt", "lesson"].map { Data($0.utf8) }, shippedDigests: ["aaa", "bbb"],
                build: 412))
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
        XCTAssertTrue(String(decoding: files.contents[2], as: UTF8.self).hasPrefix("#!/bin/bash\n"))
    }

    func test_theShippedListNamesTheSkillsAndHooksThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)
        let named = zip(
            ["SKILL.md", "zenterm-context.sh", "zenterm-prompt.sh", "zen-start/SKILL.md"], files.contents)

        for (name, data) in named {
            let digest = BundledAgentFiles.digest(of: data)
            XCTAssertTrue(
                files.isShipped(data),
                "\(name) changed. Add the line \(digest) to cli/Sources/AgentSetup/Claude/"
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

        for data in files.contents {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\u{2014}"))
        }
    }

    func test_shippedHooksReadNoJSON() throws {
        for data in try XCTUnwrap(shipped).contents[1...2] {
            let hook = String(decoding: data, as: UTF8.self)

            XCTAssertFalse(hook.contains("plutil"))
            XCTAssertFalse(hook.contains("ZEN_CONTROL_SOCK"))
        }
    }
}
