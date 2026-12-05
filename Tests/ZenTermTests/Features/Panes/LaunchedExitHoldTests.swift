import XCTest

@testable import ZenTerm

final class LaunchedExitHoldTests: XCTestCase {
    private let file = URL(fileURLWithPath: "/tmp/run.txt")

    func test_aCloseAfterTheOutputSaved_handsOverTheFileAndTheMark() throws {
        var hold = LaunchedExitHold<Int>()
        hold.watch(1)
        hold.recordMark(1, exitCode: 3)
        hold.recordEnd(1, exitCode: nil, lastLines: "boom")
        hold.recordExit(1, exitCode: nil, lastLines: "boom", outputFile: file)

        let exit = try XCTUnwrap(hold.takeAtClose(1))
        XCTAssertEqual(exit.exitCode, 3)
        XCTAssertEqual(exit.lastLines, "boom")
        XCTAssertEqual(exit.outputFile, file)
    }

    func test_aCloseWhileTheOutputSaves_handsOverTheLinesWithNoFileOrCode() throws {
        var hold = LaunchedExitHold<Int>()
        hold.watch(1)
        hold.recordEnd(1, exitCode: nil, lastLines: "boom")

        let exit = try XCTUnwrap(hold.takeAtClose(1))
        XCTAssertNil(exit.exitCode)
        XCTAssertEqual(exit.lastLines, "boom")
        XCTAssertNil(exit.outputFile)
        XCTAssertNil(hold.takeAtClose(1))
    }

    func test_aCloseWhileTheOutputSaves_handsOverTheServersCodeWhenNoMarkCame() throws {
        var hold = LaunchedExitHold<Int>()
        hold.watch(1)
        hold.recordEnd(1, exitCode: 7, lastLines: "boom")

        let exit = try XCTUnwrap(hold.takeAtClose(1))
        XCTAssertEqual(exit.exitCode, 7)
        XCTAssertEqual(exit.lastLines, "boom")
    }

    func test_anExitAlreadyTaken_isNotHandedOverAgainAtClose() {
        var hold = LaunchedExitHold<Int>()
        hold.watch(1)
        hold.recordEnd(1, exitCode: nil, lastLines: "boom")
        hold.recordExit(1, exitCode: nil, lastLines: "boom", outputFile: file)

        XCTAssertNotNil(hold.take(1))
        XCTAssertNil(hold.takeAtClose(1))
    }

    func test_aPaneThatHasNotExited_handsOverNothing() {
        var hold = LaunchedExitHold<Int>()
        hold.watch(1)
        hold.recordMark(1, exitCode: 0)

        XCTAssertNil(hold.takeAtClose(1))
    }
}
