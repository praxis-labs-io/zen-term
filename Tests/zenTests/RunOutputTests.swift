import Foundation
import XCTest

@testable import zen

final class RunOutputTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func test_aShortOutputIsSavedWhole_readableOnlyByTheUser() throws {
        let file = try XCTUnwrap(RunOutput.save("$ make\nok\n\n  \n", token: 34, in: folder))

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "$ make\nok\n")
        XCTAssertTrue(file.lastPathComponent.hasSuffix("-34.txt"))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func test_anOutputLongerThanTheFileKeeps_startsWithTheCutNotice() {
        let read = (0...RunOutput.savedLines).map { "line \($0)" }.joined(separator: "\n")

        let lines = RunOutput.contents(of: read).split(separator: "\n").map(String.init)

        XCTAssertEqual(lines.first, RunOutput.cutNotice)
        XCTAssertEqual(lines.count, RunOutput.savedLines + 1)
        XCTAssertEqual(lines[1], "line 1")
    }

    func test_onlyTheNewestFilesAreKept() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for stamp in 1...RunOutput.kept {
            try "old".write(to: folder.appendingPathComponent("\(stamp)-1.txt"), atomically: true, encoding: .utf8)
        }

        let newest = try XCTUnwrap(RunOutput.save("new", token: 2, in: folder))

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.count, RunOutput.kept)
        XCTAssertFalse(names.contains("1-1.txt"), "the oldest file stayed")
        XCTAssertTrue(names.contains(newest.lastPathComponent))
    }
}
