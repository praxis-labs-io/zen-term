import XCTest

extension XCTestCase {
    public func waitUntil(
        _ condition: @autoclosure () -> Bool, _ description: String, timeout: TimeInterval = 2,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        var holds = condition()
        while !holds, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            holds = condition()
        }
        XCTAssertTrue(holds, "timed out waiting for \(description)", file: file, line: line)
    }

    public func waitUntil(
        _ description: String, timeout: Duration = .seconds(2), file: StaticString = #filePath, line: UInt = #line,
        _ condition: () async -> Bool
    ) async {
        if await !holds(within: timeout, condition) {
            XCTFail("timed out waiting for \(description)", file: file, line: line)
        }
    }
}
