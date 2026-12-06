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
}
