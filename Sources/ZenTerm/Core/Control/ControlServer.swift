import AppLog
import ControlProtocol
import Foundation

typealias ControlReply = Result<any ControlPayload, ControlError>
typealias ControlRespond =
    @MainActor (ControlRequest, ControlHangup, @escaping @MainActor (ControlReply) -> Void) -> Void

final class ControlServer {
    static var socketPath: String { SocketListener.path(prefix: ControlEndpoint.fileNamePrefix) }

    nonisolated static let answerTimeout = TimeInterval(ControlWire.longestReplyWait)

    // How often a held request checks that its client is still connected.
    private nonisolated static let hangupCheck: TimeInterval = 0.5

    private let respond: ControlRespond
    private let idleTimeout: TimeInterval
    private let sendTimeout: TimeInterval
    private let answerTimeout: @Sendable (ControlCommand) -> TimeInterval
    private let connections = DispatchQueue(
        label: "com.zenterm.control-connections", qos: .userInitiated, attributes: .concurrent)
    private var listener: SocketListener?

    init(
        placement: SocketListener.Placement = .standard, idleTimeout: TimeInterval = 30,
        sendTimeout: TimeInterval? = nil,
        answerTimeout: @escaping @Sendable (ControlCommand) -> TimeInterval = { _ in ControlServer.answerTimeout },
        respond: @escaping ControlRespond
    ) {
        self.respond = respond
        self.idleTimeout = idleTimeout
        self.sendTimeout = sendTimeout ?? idleTimeout
        self.answerTimeout = answerTimeout
        listener = SocketListener(
            prefix: ControlEndpoint.fileNamePrefix, placement: placement, name: "ControlSocket", category: .control
        ) { [weak self] conn in self?.acceptOne(conn) }
    }

    func start() { listener?.start() }

    var holdsFlavorPath: Bool { listener?.holdsFlavorPath ?? false }

    func stop() { listener?.stop() }

    private nonisolated func acceptOne(_ conn: Int32) {
        UnixSocket.setTimeout(SO_RCVTIMEO, to: idleTimeout, on: conn)
        UnixSocket.setTimeout(SO_SNDTIMEO, to: sendTimeout, on: conn)
        connections.async { [weak self] in
            guard let self else {
                close(conn)
                return
            }
            self.serve(conn)
        }
    }

    private nonisolated func serve(_ fd: Int32) {
        defer { close(fd) }
        var reader = UnixSocket.LineReader(maxLength: ControlWire.maxLineLength)
        do {
            while let line = try reader.next(from: fd) {
                guard let answer = reply(to: line, on: fd), UnixSocket.writeAll(answer, to: fd) else { return }
            }
        } catch .lineTooLong {
            refuseOverlongLine(on: fd)
        } catch {
            return
        }
    }

    private nonisolated func refuseOverlongLine(on fd: Int32) {
        let tooLong = ControlError(.badRequest, "The request line is longer than 64 KiB.")
        _ = UnixSocket.writeAll(Self.encoded(.failure(tooLong), id: nil), to: fd)
    }

    private nonisolated func reply(to line: Data, on fd: Int32) -> Data? {
        switch ControlRequest.decode(line) {
        case .failure(let rejection):
            Log.info("ControlSocket: rejected a request, \(rejection.error.code.rawValue)", category: .control)
            return Self.encoded(.failure(rejection.error), id: rejection.id)
        case .success(let request):
            Log.info("ControlSocket: \(request.cmd.rawValue) id=\(request.id)", category: .control)
            return applyOnMain(request, on: fd).map { Self.encoded($0, id: request.id) }
        }
    }

    private nonisolated func deadline(for request: ControlRequest) -> TimeInterval {
        ControlWire.setsOwnDeadline(request.cmd)
            ? TimeInterval(ControlWire.answerWait(for: request.cmd)) : answerTimeout(request.cmd)
    }

    // Nil when the client hung up first, which leaves nobody to answer.
    private nonisolated func applyOnMain(_ request: ControlRequest, on fd: Int32) -> ControlReply? {
        final class Answer: @unchecked Sendable {
            private let lock = NSLock()
            private var reply: ControlReply?
            var settled: ControlReply? { lock.withLock { reply } }
            func settle(_ answer: ControlReply) -> Bool {
                lock.withLock {
                    guard reply == nil else { return false }
                    reply = answer
                    return true
                }
            }
        }
        let answer = Answer()
        // swiftlint:disable:next dispatch_semaphore - runs on the control socket's own connection queue, not the cooperative pool
        let answered = DispatchSemaphore(value: 0)
        let hangup = ControlHangup()
        let deadline = Date().addingTimeInterval(deadline(for: request))
        DispatchQueue.main.async { [respond] in
            MainActor.assumeIsolated {
                respond(request, hangup) { reply in
                    if answer.settle(reply) { answered.signal() }
                }
            }
        }
        while answer.settled == nil, deadline.timeIntervalSinceNow > 0 {
            let slice = min(Self.hangupCheck, deadline.timeIntervalSinceNow)
            if answered.wait(timeout: .now() + slice) == .success { break }
            guard Self.hasHungUp(fd) else { continue }
            Log.info("ControlSocket: \(request.cmd.rawValue) id=\(request.id) lost its client", category: .control)
            if answer.settle(.failure(ControlError(.failed, "The client hung up."))) {
                DispatchQueue.main.async { hangup.hangUp() }
            }
            return nil
        }
        guard let reply = answer.settled else {
            Log.info("ControlSocket: \(request.cmd.rawValue) id=\(request.id) went unanswered", category: .control)
            return .failure(ControlError(.failed, "ZenTerm did not answer."))
        }
        return reply
    }

    // Read EOF and POLLHUP both fire on a peer's shutdown(SHUT_WR); only a write-side EOF means it closed.
    private nonisolated static func hasHungUp(_ fd: Int32) -> Bool {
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

    private nonisolated static func encoded(_ reply: ControlReply, id: Int?) -> Data {
        do {
            switch reply {
            case .success(let payload): return try payload.responseLine(id: id)
            case .failure(let error): return try error.responseLine(id: id)
            }
        } catch {
            let unencodable = ControlError(.failed, "The reply could not be encoded.")
            return (try? unencodable.responseLine(id: id)) ?? Data()
        }
    }
}
