import Foundation
import XCTest

@testable import zen

final class ZenExitCodeTests: XCTestCase {
    func test_anUnknownFlagIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["list", "--bogus"]), 2)
    }

    func test_anUnknownCommandIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["frobnicate"]), 2)
    }

    func test_aSocketWithNothingListeningIsNoInstance() async {
        let code = await Zen.exitCode(running: ["list", "--socket", Zen.unreachableSocket])
        XCTAssertEqual(code, 3)
    }

    func test_anAppVerbWithNoZenTermRunningNamesItself() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("zen-none-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }

        let options = try ConnectionOptions.parse([])

        XCTAssertThrowsError(try options.client(for: .paneFocus, environment: [:], directory: empty)) {
            XCTAssertEqual(
                $0 as? ZenFailure, .noInstance("ZenTerm is not running on this Mac. `zen pane focus` needs its window.")
            )
            XCTAssertEqual(($0 as? ZenFailure)?.exitCode, 3)
        }
    }

    func test_versionIsNotAFailure() {
        XCTAssertEqual(Zen.exitCode(parsing: ["--version"]), 0)
    }

    func test_helpIsNotAFailure() {
        XCTAssertEqual(Zen.exitCode(parsing: ["--help"]), 0)
    }
}
