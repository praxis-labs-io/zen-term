import ControlProtocol
import Foundation

/// One plain-mode call straight to a running server's socket, the way `hc` makes its own: no `hc connect`, so it never
/// starts, restarts or reaches any server but the one listening at the path.
public enum ServerSocketCall {
    /// Sends `method` with `params` to the server listening at `socket` and returns its result as JSON. Blocks the
    /// calling thread up to `timeout` in all. Throws `disconnected` when nothing listens or
    /// the server hangs up, `timedOut` with no answer in time, `refused` with the server's error, and `malformedReply`.
    public static func call(
        _ method: String, _ params: [String: Any], socket: String, within timeout: TimeInterval
    ) throws(ServerError) -> Data {
        let request: Data
        do {
            request = try JSONSerialization.data(
                withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        } catch {
            throw .malformedReply("unwritable request: \(error)")
        }
        let deadline = Date(timeIntervalSinceNow: timeout)
        let fd: Int32
        do {
            fd = try UnixSocket.connect(to: socket, within: timeout)
        } catch .connect(EAGAIN) {
            throw .timedOut(method: method, seconds: timeout)
        } catch {
            throw .disconnected
        }
        defer { close(fd) }
        UnixSocket.setTimeout(SO_SNDTIMEO, to: max(0.001, deadline.timeIntervalSinceNow), on: fd)
        guard UnixSocket.writeAll(request + Data("\n".utf8), to: fd) else { throw .disconnected }
        return try reply(to: method, readingFrom: fd, until: deadline, timeout: timeout)
    }

    private static func reply(to method: String, readingFrom fd: Int32, until deadline: Date, timeout: TimeInterval)
        throws(ServerError) -> Data
    {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !line.contains(UInt8(ascii: "\n")) {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw .timedOut(method: method, seconds: timeout) }
            UnixSocket.setTimeout(SO_RCVTIMEO, to: remaining, on: fd)
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN { throw .timedOut(method: method, seconds: timeout) }
            guard count > 0 else { throw .disconnected }
            line.append(contentsOf: buffer[..<count])
        }
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw .malformedReply(String(decoding: line, as: UTF8.self))
        }
        if let error = object["error"] as? [String: Any] {
            let data = error["data"] as? [String: Any]
            throw .refused(
                kind: data?["kind"] as? String ?? "internal", message: error["message"] as? String ?? "",
                removed: data?["removed"] as? Bool ?? false)
        }
        guard let result = object["result"],
            let data = try? JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed)
        else { throw .malformedReply(String(decoding: line, as: UTF8.self)) }
        return data
    }
}
