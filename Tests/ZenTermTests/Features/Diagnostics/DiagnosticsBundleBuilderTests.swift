import XCTest

@testable import ZenTerm

final class DiagnosticsBundleBuilderTests: XCTestCase {
    private var dir: URL!
    private let report = SystemReport(
        appVersion: "0.3.0", build: "1234", osVersion: "15.5 (24F74)", architecture: "arm64")

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("diag-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func writeLog(_ name: String, _ contents: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func test_stage_writesMetadataAndCopiesLogs() throws {
        let active = try writeLog("zen-term.log", "active log\n")
        let rotated = try writeLog("zen-term.log.1", "rotated log\n")
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(report: report, logFiles: [active, rotated]).stage(into: staging)

        XCTAssertEqual(
            try String(contentsOf: staging.appendingPathComponent("metadata.txt"), encoding: .utf8),
            report.plainText)
        XCTAssertEqual(
            try String(contentsOf: staging.appendingPathComponent("zen-term.log"), encoding: .utf8),
            "active log\n")
        XCTAssertEqual(
            try String(contentsOf: staging.appendingPathComponent("zen-term.log.1"), encoding: .utf8),
            "rotated log\n")
    }

    func test_stage_skipsMissingLogsButStillWritesMetadata() throws {
        let missing = dir.appendingPathComponent("nope.log")
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(report: report, logFiles: [missing]).stage(into: staging)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: staging.appendingPathComponent("metadata.txt").path))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: staging.appendingPathComponent("nope.log").path))
    }

    func test_stage_carriesOnlyMetadataAndLogs() throws {
        let active = try writeLog("zen-term.log", "x\n")
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(report: report, logFiles: [active]).stage(into: staging)

        let entries = try FileManager.default.contentsOfDirectory(atPath: staging.path).sorted()
        XCTAssertEqual(entries, ["metadata.txt", "zen-term.log"])
    }

    func test_stage_carriesTheServerLogsAndOnlyTheRegistryFieldsThatTraceATerminal() throws {
        let state = dir.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try "core\n".write(to: state.appendingPathComponent("core.log"), atomically: true, encoding: .utf8)
        try "old holder\n".write(to: state.appendingPathComponent("holder.log.1"), atomically: true, encoding: .utf8)
        let registry: [String: Any] = [
            "next_id": 3, "drafts": ["1": "typed but unsent"], "replies": "queued",
            "terminals": [
                "1": [
                    "address": "@1", "reason": "holder_lost", "restart_env": ["TOKEN": "secret"],
                    "resume": ["token": "secret"], "scope": "secret", "argv": ["curl", "-H", "secret"],
                ]
            ],
        ]
        try JSONSerialization.data(withJSONObject: registry).write(to: state.appendingPathComponent("terminals.json"))
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(report: report, logFiles: [], serverState: state).stage(into: staging)

        let server = staging.appendingPathComponent("zen-server")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: server.path).sorted(),
            ["core.log", "holder.log.1", "terminals.json"])
        XCTAssertEqual(try String(contentsOf: server.appendingPathComponent("core.log"), encoding: .utf8), "core\n")
        let staged = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: server.appendingPathComponent("terminals.json")))
                as? [String: Any])
        XCTAssertEqual(staged.keys.sorted(), ["terminals"])
        let record = try XCTUnwrap((staged["terminals"] as? [String: Any])?["1"] as? [String: Any])
        XCTAssertEqual(record.keys.sorted(), ["address", "reason"])
        XCTAssertEqual(record["reason"] as? String, "holder_lost")
    }

    func test_stage_writesTheServerStatusBesideTheServerLogs() throws {
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(report: report, logFiles: [], serverStatus: "- Server: running")
            .stage(into: staging)

        XCTAssertEqual(
            try String(contentsOf: staging.appendingPathComponent("zen-server/status.txt"), encoding: .utf8),
            "- Server: running")
    }

    func test_stage_addsNoServerFolderForASessionThatNeverRan() throws {
        let staging = dir.appendingPathComponent("staged", isDirectory: true)

        try DiagnosticsBundleBuilder(
            report: report, logFiles: [], serverState: dir.appendingPathComponent("no-session")
        ).stage(into: staging)

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), ["metadata.txt"])
    }

    func test_build_producesZipContainingMetadataAndLogs() throws {
        let active = try writeLog("zen-term.log", "active\n")
        let destination = dir.appendingPathComponent("out.zip")

        try DiagnosticsBundleBuilder(report: report, logFiles: [active]).build(to: destination)

        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        let magic = try FileHandle(forReadingFrom: destination).readData(ofLength: 2)
        XCTAssertEqual(magic, Data("PK".utf8), "a real zip starts with the PK signature")

        let listing = try unzipListing(destination)
        XCTAssertTrue(listing.contains("metadata.txt"), "zip carries metadata; listing was:\n\(listing)")
        XCTAssertTrue(listing.contains("zen-term.log"), "zip carries the log; listing was:\n\(listing)")
    }

    private func unzipListing(_ zip: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-l", zip.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, "unzip -l failed:\n\(output)")
        return output
    }
}
