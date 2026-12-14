import Foundation
import Network
import os

// An HTTP/1.1 site on 127.0.0.1 that answers each listed path with its status and HTML, and never answers any other.
final class LoopbackSite: Sendable {
    struct Page: Sendable {
        let status: Int
        let html: String
        var method: String?
        var body: String?
        var headers: [String: String] = [:]
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackSite")
    private let pages: [String: Page]
    private let connections = OSAllocatedUnfairLock<[NWConnection]>(initialState: [])

    init(_ pages: [String: Page]) async throws {
        self.pages = pages
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func url(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)\(path)")!
    }

    func stop() {
        let open = connections.withLock { open in
            defer { open.removeAll() }
            return open
        }
        for connection in open { connection.cancel() }
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connections.withLock { $0.append(connection) }
        connection.start(queue: queue)
        read(connection, received: Data())
    }

    private func read(_ connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else { return }
            let received = received + (data ?? Data())
            guard let head = String(data: received, encoding: .utf8), head.contains("\r\n\r\n") else {
                if !isComplete { self.read(connection, received: received) }
                return
            }
            let request = head.split(separator: " ")
            let path = request.dropFirst().first.map(String.init) ?? "/"
            guard let page = self.pages[path] else { return }
            if let method = page.method, request.first.map(String.init) != method {
                connection.cancel()
                return
            }
            if let body = page.body, let range = received.range(of: Data("\r\n\r\n".utf8)) {
                let payload = received[range.upperBound...]
                if payload.count < body.utf8.count, !isComplete {
                    self.read(connection, received: received)
                    return
                }
                guard String(decoding: payload, as: UTF8.self) == body else {
                    connection.cancel()
                    return
                }
            }
            let body = Data(page.html.utf8)
            let header =
                "HTTP/1.1 \(page.status) Status\r\nContent-Type: text/html\r\nContent-Length: \(body.count)\r\n"
                + page.headers.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)\r\n" }.joined()
                + "Connection: close\r\n\r\n"
            connection.send(
                content: Data(header.utf8) + body,
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
