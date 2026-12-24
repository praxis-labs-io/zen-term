import ControlProtocol
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class ControlServerTests: XCTestCase {
    private var server: ControlServer?
    private var path = ""
    private var appliedOnMain: [Bool] = []
    private var held: [ControlCommand: (ControlReply) -> Void] = [:]
    private var hungUp: XCTestExpectation?
    private static let hugeReply = String(repeating: "x", count: 4 << 20)

    override func setUp() {
        super.setUp()
        path = "/tmp/zt-control-\(getpid())-\(name.hashValue & 0xFFFF).sock"
        appliedOnMain = []
        held = [:]
        let answerTimeout: @Sendable (ControlCommand) -> TimeInterval = { command in
            switch command {
            case .tabSelect, .sshAskpass: 0.1
            default: ControlServer.answerTimeout
            }
        }
        let server = ControlServer(
            placement: .fixed(path), idleTimeout: 5, sendTimeout: 0.1, answerTimeout: answerTimeout
        ) { [unowned self] request, hangup, reply in
            appliedOnMain.append(Thread.isMainThread)
            switch request.cmd {
            case .sshAskpass where request.args.prompt == nil:
                let hungUp = hungUp
                hangup.onHangup { hungUp?.fulfill() }
            case .sshAskpass, .tabSelect:
                held[request.cmd] = reply
            case .view:
                DispatchQueue.main.async {
                    reply(.success(HelloResult(app: "later-\(request.id)")))
                    reply(.success(HelloResult(app: "twice-\(request.id)")))
                }
            case .paneFocus:
                reply(.success(HelloResult(app: Self.hugeReply)))
            default:
                reply(.success(HelloResult(app: "test-\(request.id)")))
            }
        }
        server.start()
        self.server = server
    }

    override func tearDown() {
        server?.stop()
        server = nil
        super.tearDown()
    }

    private func exchange(_ lines: [String], expecting count: Int) throws -> [String] {
        try start(lines, expecting: count)()
    }

    private func start(_ lines: [String], expecting count: Int) throws -> () -> [String] {
        let fd = try UnixSocket.connect(to: path)
        let done = expectation(description: "replies read")
        var replies: [String] = []
        DispatchQueue.global().async {
            defer {
                close(fd)
                done.fulfill()
            }
            for line in lines { _ = UnixSocket.writeAll(Data((line + "\n").utf8), to: fd) }
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var pending = Data()
            var byte: UInt8 = 0
            while replies.count < count, read(fd, &byte, 1) == 1 {
                if byte == 0x0A {
                    replies.append(String(decoding: pending, as: UTF8.self))
                    pending.removeAll()
                } else {
                    pending.append(byte)
                }
            }
        }
        return { [self] in
            wait(for: [done], timeout: 5)
            return replies
        }
    }

    // A request nobody answers fails only once the server's fixed deadline has passed since it was sent.
    private func passTheFixedDeadline() throws {
        let replies = try exchange([#"{"v":1,"id":9,"cmd":"tab.select"}"#], expecting: 1)
        XCTAssertEqual(try decode(XCTUnwrap(replies.first), as: NoPayload.self).error?.code, .failed)
    }

    private func answerTheHeldWait() throws {
        try XCTUnwrap(held[.sshAskpass])(.success(HelloResult(app: "held-1")))
    }

    private func decode<P>(_ line: String, as: P.Type) throws -> ControlResponse<P> {
        try JSONDecoder().decode(ControlResponse<P>.self, from: Data(line.utf8))
    }

    func test_answersARequestWithItsID() throws {
        let replies = try exchange([#"{"v":1,"id":7,"cmd":"tab.rename"}"#], expecting: 1)
        let response = try decode(XCTUnwrap(replies.first), as: HelloResult.self)
        XCTAssertEqual(response.id, 7)
        XCTAssertTrue(response.ok)
        XCTAssertEqual(response.result, HelloResult(app: "test-7"))
        XCTAssertEqual(appliedOnMain, [true])
    }

    func test_aReplyThatArrivesLaterIsWrittenOnceAndInOrder() throws {
        let replies = try exchange(
            [
                #"{"v":1,"id":1,"cmd":"view"}"#, #"{"v":1,"id":2,"cmd":"tab.rename"}"#,
                #"{"v":1,"id":3,"cmd":"tab.rename"}"#,
            ],
            expecting: 3)
        let answered = try replies.map { try decode($0, as: HelloResult.self).result?.app }
        XCTAssertEqual(answered, ["later-1", "test-2", "test-3"])
    }

    func test_aRequestNobodyAnswersFailsAndTheConnectionStaysUsable() throws {
        let replies = try exchange(
            [#"{"v":1,"id":1,"cmd":"tab.select"}"#, #"{"v":1,"id":2,"cmd":"tab.rename"}"#], expecting: 2)
        guard replies.count == 2 else { return XCTFail("expected two replies, got \(replies)") }
        let unanswered = try decode(replies[0], as: NoPayload.self)
        XCTAssertEqual(unanswered.id, 1)
        XCTAssertEqual(unanswered.error?.code, .failed)
        XCTAssertEqual(unanswered.error?.message, "ZenTerm did not answer.")
        XCTAssertEqual(try decode(replies[1], as: HelloResult.self).result, HelloResult(app: "test-2"))
        try XCTUnwrap(held[.tabSelect])(.success(HelloResult(app: "too-late-1")))
    }

    func test_aClientThatStopsReadingIsDroppedMidReply() throws {
        let fd = try UnixSocket.connect(to: path)
        defer { close(fd) }
        _ = UnixSocket.writeAll(Data((#"{"v":1,"id":1,"cmd":"pane.focus"}"# + "\n").utf8), to: fd)

        waitUntil(Self.peerHasClosed(fd), "the server to give up on the stalled write", timeout: 5)

        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var received = 0
        var last = 0
        var chunk = [UInt8](repeating: 0, count: 65536)
        repeat {
            last = read(fd, &chunk, chunk.count)
            if last > 0 { received += last }
        } while last > 0
        XCTAssertEqual(last, 0, "the server closes the connection rather than blocking on the write")
        XCTAssertGreaterThan(received, 0, "the reply started before the client stalled")
        XCTAssertLessThan(received, Self.hugeReply.utf8.count, "the reply was cut off, not finished")
    }

    private static func peerHasClosed(_ fd: Int32) -> Bool {
        let queue = kqueue()
        guard queue >= 0 else { return false }
        defer { close(queue) }
        var change = kevent(
            ident: UInt(fd), filter: Int16(EVFILT_WRITE), flags: UInt16(EV_ADD), fflags: 0, data: 0, udata: nil)
        var event = kevent()
        var now = timespec(tv_sec: 0, tv_nsec: 0)
        guard kevent(queue, &change, 1, &event, 1, &now) == 1 else { return false }
        return event.flags & UInt16(EV_EOF) != 0
    }

    func test_aLoginAnswerIsAnsweredPastTheFixedDeadline_sinceItSetsItsOwn() throws {
        let answered = try start(
            [#"{"v":1,"id":1,"cmd":"ssh.askpass","args":{"prompt":"Password:"}}"#], expecting: 1)
        waitUntil(held[.sshAskpass] != nil, "the held wait to reach the responder")

        try passTheFixedDeadline()
        try answerTheHeldWait()

        let replies = answered()
        XCTAssertEqual(try decode(XCTUnwrap(replies.first), as: HelloResult.self).result, HelloResult(app: "held-1"))
    }

    func test_aClientThatHangsUpOnAHeldWaitTellsTheResponder() throws {
        let hungUp = expectation(description: "the hold hears the hangup")
        self.hungUp = hungUp
        let fd = try UnixSocket.connect(to: path)
        _ = UnixSocket.writeAll(
            Data((#"{"v":1,"id":1,"cmd":"ssh.askpass"}"# + "\n").utf8), to: fd)
        waitUntil(!appliedOnMain.isEmpty, "the held wait to reach the responder")
        close(fd)
        wait(for: [hungUp], timeout: 3)
    }

    func test_aClientThatShutsItsWriteSideStillGetsAHeldAnswer() throws {
        let fd = try UnixSocket.connect(to: path)
        defer { close(fd) }
        let done = expectation(description: "the held reply arrives")
        var reply = Data()
        DispatchQueue.global().async {
            defer { done.fulfill() }
            _ = UnixSocket.writeAll(
                Data((#"{"v":1,"id":1,"cmd":"ssh.askpass","args":{"prompt":"Password:"}}"# + "\n").utf8),
                to: fd)
            shutdown(fd, SHUT_WR)
            var timeout = timeval(tv_sec: 4, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var chunk = [UInt8](repeating: 0, count: 1024)
            while !reply.contains(0x0A) {
                let n = read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                reply.append(contentsOf: chunk[0..<n])
            }
        }
        waitUntil(held[.sshAskpass] != nil, "the held wait to reach the responder")
        try passTheFixedDeadline()
        try answerTheHeldWait()
        wait(for: [done], timeout: 6)
        let line = try XCTUnwrap(String(decoding: reply, as: UTF8.self).split(separator: "\n").first)
        XCTAssertEqual(try decode(String(line), as: HelloResult.self).result, HelloResult(app: "held-1"))
    }

    func test_malformedLineIsABadRequestAndTheConnectionStaysUsable() throws {
        let replies = try exchange(["garbage not json", #"{"v":1,"id":2,"cmd":"tab.rename"}"#], expecting: 2)
        guard replies.count == 2 else { return XCTFail("expected two replies, got \(replies)") }
        let rejected = try decode(replies[0], as: NoPayload.self)
        XCTAssertFalse(rejected.ok)
        XCTAssertNil(rejected.id)
        XCTAssertEqual(rejected.error?.code, .badRequest)
        let answered = try decode(replies[1], as: HelloResult.self)
        XCTAssertEqual(answered.id, 2)
        XCTAssertEqual(answered.result, HelloResult(app: "test-2"))
    }

    func test_unknownCommandIsUnknownCommandAndNeverReachesMain() throws {
        let replies = try exchange([#"{"v":1,"id":3,"cmd":"tab.explode"}"#], expecting: 1)
        let response = try decode(XCTUnwrap(replies.first), as: NoPayload.self)
        XCTAssertEqual(response.id, 3)
        XCTAssertEqual(response.error?.code, .unknownCommand)
        XCTAssertEqual(appliedOnMain, [])
    }

    func test_newerVersionIsUnsupported() throws {
        let replies = try exchange([#"{"v":9,"id":4,"cmd":"tab.rename"}"#], expecting: 1)
        let response = try decode(XCTUnwrap(replies.first), as: NoPayload.self)
        XCTAssertEqual(response.error?.code, .unsupportedVersion)
        XCTAssertEqual(response.v, 1)
    }

    private func paddedHello(length: Int) -> String {
        let head = #"{"v":1,"id":5,"cmd":"tab.rename","pad":""#
        let tail = #""}"#
        return head + String(repeating: "x", count: length - head.count - tail.count) + tail
    }

    func test_anOverlongLineIsRefusedAndTheConnectionClosed() throws {
        let line = try XCTUnwrap(firstReply(toRaw: String(repeating: "x", count: ControlWire.maxLineLength + 10)))
        XCTAssertEqual(try decode(line, as: NoPayload.self).error?.code, .badRequest)
    }

    func test_anOverlongLineWhoseNewlineArrivesWithItIsRefused() throws {
        let request = paddedHello(length: ControlWire.maxLineLength + 10)
        XCTAssertEqual(request.utf8.count, ControlWire.maxLineLength + 10)

        let line = try XCTUnwrap(firstReply(toRaw: request + "\n"))

        let response = try decode(line, as: NoPayload.self)
        XCTAssertEqual(response.error?.code, .badRequest, line)
        XCTAssertNil(response.id)
        XCTAssertEqual(appliedOnMain, [])
    }

    func test_aLineAtTheLimitIsAnswered() throws {
        let line = try XCTUnwrap(firstReply(toRaw: paddedHello(length: ControlWire.maxLineLength) + "\n"))
        XCTAssertEqual(try decode(line, as: HelloResult.self).id, 5)
    }

    private func firstReply(toRaw payload: String) throws -> String? {
        let fd = try UnixSocket.connect(to: path)
        defer { close(fd) }
        let done = expectation(description: "first reply")
        var reply = Data()
        DispatchQueue.global().async {
            defer { done.fulfill() }
            _ = UnixSocket.writeAll(Data(payload.utf8), to: fd)
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var chunk = [UInt8](repeating: 0, count: 1024)
            while !reply.contains(0x0A) {
                let n = read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                reply.append(contentsOf: chunk[0..<n])
            }
        }
        wait(for: [done], timeout: 5)
        return String(decoding: reply, as: UTF8.self).split(separator: "\n").first.map(String.init)
    }

    func test_socketFileIsOwnerOnly() throws {
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
        XCTAssertEqual(mode, 0o600)
    }

    func test_defaultPathNamesTheFlavorBesideTheNavSocket() {
        XCTAssertTrue(ControlServer.socketPath.hasSuffix("/ZenTerm/control.\(SocketFlavor.current).sock"))
        XCTAssertEqual(
            URL(fileURLWithPath: ControlServer.socketPath).deletingLastPathComponent(),
            URL(fileURLWithPath: NavSocketServer.socketPath).deletingLastPathComponent())
    }
}
