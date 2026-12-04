import XCTest

@testable import ServerKit

final class ServerHelloTests: XCTestCase {
    func test_aHelloReplyNamingAnotherGenerationIsRefused() {
        let reply = Data(#"{"jsonrpc":"2.0","id":0,"result":{"generation":2,"framed":true}}"#.utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 1)) {
            XCTAssertEqual($0 as? ServerError, .unsupportedGeneration(app: 1, server: 2))
        }
    }

    func test_aHelloRefusedForItsGenerationReadsTheServersGenerationFromTheHint() {
        let reply = Data(
            #"{"jsonrpc":"2.0","id":0,"error":{"code":-32000,"message":"protocol generation 2 not supported","data":{"kind":"unsupported_generation","hint":"this core speaks generation 1"}}}"#
                .utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 2)) {
            XCTAssertEqual($0 as? ServerError, .unsupportedGeneration(app: 2, server: 1))
        }
    }

    func test_aHelloThatStaysInPlainModeIsRefused() {
        let reply = Data(#"{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":false}}"#.utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 1))
    }
}
