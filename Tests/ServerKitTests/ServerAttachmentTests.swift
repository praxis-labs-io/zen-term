import XCTest
import ZenTermTestSupport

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

    func test_eachSizeNotice_readsAsWhoSetsTheSize_andAResizeAsTheGrid() {
        let notices: [(String, ServerAttachment.Event)] = [
            (#"{"machine":"core-b"}"#, .sizedBy(.machine("core-b"))),
            ("{}", .sizedBy(.thisViewer)),
            (#"{"nobody":true}"#, .sizedBy(.nobody)),
            (#"{"machine":null}"#, .sizedBy(.unknownMachine)),
        ]
        let arrived = expectation(description: "every notice arrives")
        arrived.expectedFulfillmentCount = notices.count + 1
        let log = StreamLog()
        let attachment = ServerAttachment(
            connection: ServerConnection(endpoint: endpoint), address: "t1", columns: 80, rows: 24, display: nil,
            shown: true,
            onEvent: {
                log.record($0)
                arrived.fulfill()
            })
        XCTAssertTrue(attachment.bind(5, program: nil, announce: false))
        let link = ServerLink(endpoint: endpoint)
        for (payload, _) in notices {
            attachment.receive(ServerFrame(channel: 5, kind: .sizedBy, payload: Data(payload.utf8)), at: 1, on: link)
        }
        attachment.receive(ServerFrame(channel: 5, kind: .resize, payload: Data([0x2c, 0x01, 30, 0])), at: 1, on: link)
        wait(for: [arrived], timeout: 5)

        XCTAssertEqual(log.events, notices.map(\.1) + [.sized(columns: 300, rows: 30)])
    }

    func test_aCloseWithAReasonEndsTheStreamWithIt() {
        let reason = Data(#"{"reason":"exited","exit_code":0,"signal":null}"#.utf8)
        let (ending, _) = ending(after: ServerFrame(channel: 5, kind: .close, payload: reason))
        XCTAssertEqual(ending, TerminalEnding(reason: "exited", exitCode: 0))
    }
}
