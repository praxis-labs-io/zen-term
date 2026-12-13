import ControlProtocol
import Foundation

/// Sends one request over its own connection and waits for the matching response.
struct ControlClient {
    private static let maxReplyLength = 64 * 1024 * 1024

    let path: String
    let caller: ControlCaller?
    var replyTimeout: time_t = 10

    // A held command's app answers at its own deadline and gives up past its margin; the client outwaits both.
    static func replyTimeout(for cmd: ControlCommand) -> time_t {
        time_t(ControlWire.answerWait(for: cmd) + ControlWire.answerMargin)
    }

    func send<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), expecting: Payload.Type
    ) throws(ZenFailure) -> Payload {
        switch try answer(cmd, args, expecting: Payload.self) {
        case .success(let result): return result
        case .failure(let error): throw Self.failure(error)
        }
    }

    // The app's own error, for a caller that reads its code or details instead of printing it.
    func answer<Payload: ControlPayload>(
        _ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(), expecting: Payload.Type
    ) throws(ZenFailure) -> Result<Payload, ControlError> {
        try Self.decode(
            try exchange(ControlRequest(id: 1, cmd: cmd, args: args, caller: caller)), expecting: Payload.self)
    }

    // A relayed caller the app no longer shows has no app to reach, as no running app does.
    static func failure(_ error: ControlError) -> ZenFailure {
        error.code == .notShown ? .noInstance(error.message) : .app(describe(error))
    }

    private func exchange(_ request: ControlRequest) throws(ZenFailure) -> Data {
        let fd: Int32
        do {
            fd = try UnixSocket.connect(to: path)
        } catch {
            throw .noInstance("Couldn't connect to ZenTerm at \(path).")
        }
        defer { close(fd) }
        UnixSocket.setTimeout(SO_RCVTIMEO, to: TimeInterval(replyTimeout), on: fd)
        guard let line = try? ControlWire.line(request), UnixSocket.writeAll(line, to: fd) else {
            throw .noInstance("Couldn't send the request to ZenTerm at \(path).")
        }
        return try readLine(from: fd)
    }

    static func decode<Payload: ControlPayload>(_ reply: Data, expecting: Payload.Type) throws(ZenFailure)
        -> Result<Payload, ControlError>
    {
        if let spoken = try? JSONDecoder().decode(SpokenVersion.self, from: reply).v, spoken > ControlWire.version {
            throw .app(
                "ZenTerm speaks protocol version \(spoken), and this zen speaks \(ControlWire.version). "
                    + "Run the zen inside that ZenTerm, at ZenTerm.app/Contents/MacOS/zen.")
        }
        let response: ControlResponse<Payload>
        do {
            response = try JSONDecoder().decode(ControlResponse<Payload>.self, from: reply)
        } catch {
            throw .app("ZenTerm sent a reply zen can't read.")
        }
        if let error = response.error { return .failure(error) }
        guard response.ok, let result = response.result else { throw .app("ZenTerm sent an empty reply.") }
        return .success(result)
    }

    static func describe(_ error: ControlError) -> String {
        let head = "\(error.message) (\(error.code.rawValue))"
        guard error.code == .refused, let details = error.details else { return head }
        let panes = details.panes.map { pane in
            "  "
                + [pane.argument, pane.title.isEmpty ? nil : pane.title, pane.cwd].compactMap { $0 }
                .joined(separator: "  ")
        }
        let floats = details.floats.map { "  \($0) float" }
        let files = (details.files ?? []).map { "  \($0)" }
        return ([head] + files + panes + floats + ["Pass --force to go ahead."]).joined(separator: "\n")
    }

    private struct SpokenVersion: Decodable { let v: Int }

    private func readLine(from fd: Int32) throws(ZenFailure) -> Data {
        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &chunk, chunk.count)
            let readError = n < 0 ? errno : 0
            if readError == EINTR { continue }
            if readError == EAGAIN || readError == EWOULDBLOCK {
                throw .app("ZenTerm didn't answer within \(replyTimeout) seconds.")
            }
            guard n > 0 else { throw .noInstance("ZenTerm closed the connection without answering.") }
            reply.append(contentsOf: chunk[0..<n])
            if let newline = reply.firstIndex(of: 0x0A) { return reply.prefix(upTo: newline) }
            if reply.count > Self.maxReplyLength { throw .app("ZenTerm's reply is longer than 64 MiB.") }
        }
    }
}
