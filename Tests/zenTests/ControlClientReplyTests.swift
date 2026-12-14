import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct ControlClientReplyTests {
    @Test func readsAReplyAcrossChunksAndStopsAtTheFirstNewline() throws {
        let result = HelloResult(app: String(repeating: "é", count: 128 * 1024))
        let reply = try result.responseLine(id: 1) + Data("trailing bytes\n".utf8)
        var offset = reply.startIndex
        try withClient { _, buffer, capacity in
            let end = min(offset + capacity, reply.endIndex)
            let count = reply.copyBytes(
                to: UnsafeMutableRawBufferPointer(start: buffer, count: capacity), from: offset..<end)
            offset = end
            return count
        } exercise: { client in
            let decoded = try client.send(.view, expecting: HelloResult.self)
            #expect(decoded == result)
        }
    }

    @Test func refusesAReplyWhenTheNewlineArrivesWithExcessBytes() throws {
        var remaining = 64 * 1024 * 1024
        try withClient { _, buffer, capacity in
            let bytes = UnsafeMutableRawBufferPointer(start: buffer, count: capacity)
            guard remaining > 0 else { return Data("x\n".utf8).copyBytes(to: bytes) }
            let count = min(remaining, capacity)
            _ = UnsafeMutableRawBufferPointer(start: buffer, count: count)
                .initializeMemory(as: UInt8.self, repeating: 0x78)
            remaining -= count
            return count
        } exercise: { client in
            #expect(throws: ZenFailure.app("ZenTerm's reply is longer than 64 MiB.")) {
                try client.send(.view, expecting: HelloResult.self)
            }
        }
    }

    private func withClient(
        receive: @escaping UnixSocket.LineReader.Receive, exercise: (ControlClient) throws -> Void
    ) throws {
        var sockets: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        let fd = sockets[0]
        defer { close(sockets[1]) }
        try exercise(ControlClient(path: "", caller: nil, connect: { _ in fd }, receive: receive))
    }
}
