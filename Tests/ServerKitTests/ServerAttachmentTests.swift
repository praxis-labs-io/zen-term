import XCTest

@testable import ServerKit

final class ServerAttachmentTests: XCTestCase {
    private let endpoint = ServerEndpoint(executable: URL(fileURLWithPath: "/usr/bin/false"))

    private func ending(after close: ServerFrame) -> (TerminalEnding?, ServerAttachment) {
        let connection = ServerConnection(endpoint: endpoint)
        let ended = expectation(description: "the stream ends")
        let log = StreamLog()
        let attachment = ServerAttachment(
            connection: connection, address: "t1", columns: 80, rows: 24, display: nil, shown: true,
            onEvent: {
                log.record($0)
                ended.fulfill()
            })
        XCTAssertTrue(attachment.bind(close.channel, program: nil, announce: false))
        attachment.receive(close, at: 1, on: ServerLink(endpoint: endpoint))
        wait(for: [ended], timeout: 5)
        return (log.ending, attachment)
    }

    func test_aCloseWithoutAReasonStillEndsTheStream() {
        let (ending, attachment) = ending(after: ServerFrame(channel: 5, kind: .close))
        XCTAssertEqual(ending, TerminalEnding(reason: "closed"))
        XCTAssertNil(attachment.channel)
    }

    func test_aCloseWithAReasonEndsTheStreamWithIt() {
        let reason = Data(#"{"reason":"exited","exit_code":0,"signal":null}"#.utf8)
        let (ending, _) = ending(after: ServerFrame(channel: 5, kind: .close, payload: reason))
        XCTAssertEqual(ending, TerminalEnding(reason: "exited", exitCode: 0))
    }
}
