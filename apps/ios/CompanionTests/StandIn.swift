import Foundation
import Network
import Synchronization

/// A program on a port of this device that answers as it is told, in place of the bridge. It keeps what it was sent.
final class StandIn: Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let text: String
    }

    struct Response: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data("{}".utf8)
        /// Whether the line stays open after the body, as the list's does.
        var staysOpen = false
        /// Whether it hangs up instead of answering.
        var hangsUp = false
    }

    private let listener: NWListener
    private let heardSoFar = Mutex<[Request]>([])
    private let open = Mutex<[NWConnection]>([])
    private let answer: @Sendable (Request) async -> Response

    var heard: [Request] { heardSoFar.withLock { $0 } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(_ answer: @escaping @Sendable (Request) async -> Response) async throws {
        self.answer = answer
        let here = NWParameters.tcp
        here.requiredInterfaceType = .loopback
        listener = try NWListener(using: here)
        listener.newConnectionHandler = { [weak self] connection in
            self?.open.withLock { $0.append(connection) }
            connection.start(queue: .global())
            self?.listen(to: connection, after: Data())
        }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if $0 == .ready { ready.resume() } }
            listener.start(queue: .global())
        }
    }

    deinit {
        listener.cancel()
        hangUp()
    }

    /// Drops every open line, as a program that ends does.
    func hangUp() {
        for connection in open.withLock({ $0 }) { connection.cancel() }
    }

    private func listen(to connection: NWConnection, after before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isOver, _ in
            guard let self, let data else { return }
            let all = before + data
            guard let request = Self.request(in: all) else {
                if !isOver { listen(to: connection, after: all) }
                return
            }
            heardSoFar.withLock { $0.append(request) }
            Task { await self.reply(to: request, on: connection) }
        }
    }

    private func reply(to request: Request, on connection: NWConnection) async {
        let response = await answer(request)
        guard !response.hangsUp else { return connection.cancel() }
        var head = "HTTP/1.1 \(response.status) Made Up\r\nConnection: close\r\n"
        if !response.staysOpen { head += "Content-Length: \(response.body.count)\r\n" }
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        connection.send(
            content: Data("\(head)\r\n".utf8) + response.body,
            completion: .contentProcessed { _ in if !response.staysOpen { connection.cancel() } })
    }

    private static func request(in data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ").map(String.init)
        let headers = lines.dropFirst().reduce(into: [String: String]()) { headers, line in
            let parts = line.split(separator: ":", maxSplits: 1)
            headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        let body = data[end.upperBound...]
        guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }
        return Request(method: start[0], path: start[1], headers: headers, text: String(decoding: body, as: UTF8.self))
    }
}
