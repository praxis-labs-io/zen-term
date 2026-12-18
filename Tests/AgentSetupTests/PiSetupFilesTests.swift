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

    func test_readsTheFilesInTheAppsResources() throws {
        XCTAssertEqual(
            BundledAgentFiles.bundled(for: .pi, beside: try makeApp()),
            BundledAgentFiles(
                [Data("extension".utf8)],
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

        XCTAssertEqual(files.contents.count, 1)
        XCTAssertTrue(String(decoding: files.contents[0], as: UTF8.self).contains("before_agent_start"))
    }

    func test_theShippedListNamesTheExtensionThisBuildShips() throws {
        let files = try XCTUnwrap(shipped)

        let digest = BundledAgentFiles.digest(of: files.contents[0])
        XCTAssertTrue(
            files.isShipped(files.contents[0]),
            "zenterm.js changed. Add the line \(digest) to Sources/AgentSetup/Pi/"
                + "\(BundledAgentFiles.shippedDigestsFileName), so the next build can replace this copy.")
    }

    func test_theShippedListNamesThePiSkillsTheMigrationCanRetire() throws {
        let digests = try XCTUnwrap(shipped).shippedDigests
        for skill in [
            "cafbb82058115559fb9a467be1998de9c3bebf74faaf923159a811148af6e5a0",
            "bf7a35d2e5be1def2604e86b12dbf1ee71a2f26ddf7600ad5d60966a34f9af0b",
        ] {
            XCTAssertTrue(digests.contains("\(skill)  skills/zen/SKILL.md"), skill)
        }
    }

    func test_theBootstrapPassesItsNodeTests() throws {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let hasNode = path.split(separator: ":").contains { folder in
            let executable = URL(fileURLWithPath: String(folder)).appendingPathComponent("node")
            return FileManager.default.isExecutableFile(atPath: executable.path)
        }
        guard hasNode else { throw XCTSkip("Node is not installed") }
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", "--test", "bin/tests/pi-bootstrap.mjs"]
        process.currentDirectoryURL = repository
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0, text)
    }

    func test_theShippedExtensionHasNoEmDashes() throws {
        let files = try XCTUnwrap(shipped)

        XCTAssertFalse(String(decoding: files.contents[0], as: UTF8.self).contains("\u{2014}"))
    }
}
