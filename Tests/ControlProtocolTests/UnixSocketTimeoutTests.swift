import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct UnixSocketTimeoutTests {
    private func readTime(after timeout: TimeInterval) throws -> (result: Int, errno: Int32, seconds: Double) {
        var pair: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[0]) }
        UnixSocket.setTimeout(SO_RCVTIMEO, to: timeout, on: pair[0])
        let peer = pair[1]
        UnixSocket.disableSigpipe(on: peer)
        let ended = DispatchSemaphore(value: 0)
        defer { ended.signal() }
        DispatchQueue.global().async {
            _ = ended.wait(timeout: .now() + 2)
            _ = write(peer, "x", 1)
            close(peer)
        }
        var byte: UInt8 = 0
        let started = ContinuousClock.now
        let result = read(pair[0], &byte, 1)
        let code = errno
        let elapsed = ContinuousClock.now - started
        return (result, code, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    @Test func aSubSecondTimeoutEndsAReadThatHearsNothing() throws {
        let got = try readTime(after: 0.2)

        #expect(got.result == -1, "the read outlived its timeout until the peer wrote")
        #expect(got.errno == EAGAIN)
        #expect(got.seconds >= 0.15)
        #expect(got.seconds < 0.9, "the timeout was rounded up to a whole second")
    }
}
