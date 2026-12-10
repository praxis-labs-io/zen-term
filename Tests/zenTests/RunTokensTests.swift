import Foundation
import XCTest

@testable import zen

final class RunTokensTests: XCTestCase {
    func test_eachRunTakesATokenPastTheLastOneTaken_andTheListingsWhenItIsLarger() throws {
        let file = RunTokens.file(core: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }

        let first = try XCTUnwrap(RunTokens.lock(file))
        XCTAssertEqual(first.take(atLeast: 10), 10)
        first.unlock()
        let second = try XCTUnwrap(RunTokens.lock(file))
        XCTAssertEqual(second.take(atLeast: 10), 11, "a run that read the same listing took the same token")
        second.unlock()
        let third = try XCTUnwrap(RunTokens.lock(file))
        XCTAssertEqual(third.take(atLeast: 40), 40)
        third.unlock()
    }

    func test_aFileThatCannotBeOpened_reservesNothing() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)", isDirectory: true)

        XCTAssertNil(RunTokens.lock(RunTokens.file(core: "c", in: missing)))
    }
}
