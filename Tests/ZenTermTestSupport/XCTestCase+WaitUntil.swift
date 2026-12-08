import XCTest

extension XCTestCase {
    public func waitUntil(
        _ condition: @autoclosure () -> Bool, _ description: String, timeout: TimeInterval = 2,
        mode: RunLoop.Mode = .default, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        var holds = condition()
        while !holds, Date() < deadline {
            // swiftlint:disable:next real_time_wait_in_tests - the run-loop poll every synchronous event wait shares
            RunLoop.current.run(mode: mode, before: Date().addingTimeInterval(0.01))
            holds = condition()
        }
        XCTAssertTrue(holds, "timed out waiting for \(description)", file: file, line: line)
    }

    public func waitUntil(
        _ description: String, timeout: Duration = .seconds(2), file: StaticString = #filePath, line: UInt = #line,
        _ condition: () async throws -> Bool
    ) async {
        if let failure = await timedOut(waitingFor: description, within: timeout, condition) {
            XCTFail(failure, file: file, line: line)
        }
    }
}
