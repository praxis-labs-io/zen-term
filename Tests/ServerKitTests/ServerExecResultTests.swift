import XCTest

@testable import ServerKit

final class ServerExecResultTests: XCTestCase {
    func test_aReplyDecodesItsBase64OutputAndTimeout() throws {
        let reply = Data(
            #"{"code":null,"signal":15,"stdout":"bWFpbgo=","stderr":"","truncated":false,"timed_out":true,"ms":60001}"#
                .utf8)

        let result = try JSONDecoder().decode(ServerExecResult.self, from: reply)

        XCTAssertEqual(
            result, ServerExecResult(code: nil, signal: 15, stdout: Data("main\n".utf8), stderr: Data(), timedOut: true)
        )
    }

    func test_aReplyWithNoSignalDecodesItsExitCode() throws {
        let reply = Data(
            #"{"code":128,"stdout":"","stderr":"ZmF0YWw=","truncated":true,"timed_out":false,"ms":6}"#.utf8)

        let result = try JSONDecoder().decode(ServerExecResult.self, from: reply)

        XCTAssertEqual(result.code, 128)
        XCTAssertNil(result.signal)
        XCTAssertEqual(result.stderr, Data("fatal".utf8))
        XCTAssertFalse(result.timedOut)
        XCTAssertTrue(result.truncated)
    }
}
