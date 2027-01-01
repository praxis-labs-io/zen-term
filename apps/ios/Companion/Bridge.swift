import Foundation

enum BridgeError: Error, Equatable {
    case away
    /// Something answered without showing that it is the bridge: another program, or a bridge too old to show it.
    case unproven
    /// What answered does not hold this phone's token.
    case anotherBridge
    /// The bridge answered, and says why it did not act.
    case declined(String)
}

/// The program on the Mac that the app talks to, and the token that only the two of them hold.
struct Bridge: Codable, Hashable, Sendable {
    let address: URL
    let token: String

    /// Reads the code the Mac shows. A code is refused unless its address is https, or this device for the simulator.
    init?(code: String) {
        guard let bridge = try? JSONDecoder().decode(Bridge.self, from: Data(code.utf8)),
            bridge.address.scheme == "https" || bridge.address.host() == "localhost",
            !bridge.token.isEmpty
        else { return nil }
        self = bridge
    }

    /// The list now, and again at each change. It throws once the bridge has sent nothing for longer than its beat.
    func lists() -> AsyncThrowingStream<RunningList, Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                do {
                    let (bytes, response) = try await line.bytes(for: request("api/home", quietFor: 20))
                    try check(response)
                    var list = Data()
                    for try await byte in bytes {
                        guard byte == UInt8(ascii: "\n") else {
                            list.append(byte)
                            continue
                        }
                        if !list.isEmpty { continuation.yield(try JSONDecoder().decode(RunningList.self, from: list)) }
                        list.removeAll(keepingCapacity: true)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    func theme() async throws -> Theme {
        try await answer(to: request("theme.json", quietFor: 10))
    }

    /// The terminal now. Its conversation comes without its items when they are the version the app has `seen`.
    /// Its program draws for `fit` until the next read without one.
    func read(_ terminal: String, seen: String?, fit: GridSize?) async throws -> TerminalReading {
        try await answer(to: post("api/read", Look(terminal: terminal, seen: seen ?? "", fit: fit), quietFor: 10))
    }

    private struct Look: Encodable {
        let terminal: String
        let seen: String
        let fit: GridSize?
    }

    /// Runs one action. The bridge checks it against the terminal as it is now, and answers within 35 seconds.
    func act(_ action: TerminalAction) async throws -> ActionAnswer {
        try await answer(to: post("api/act", action, quietFor: 35))
    }

    /// Sends a picture ahead of its message, and answers the name to give with it.
    func send(_ picture: Picture) async throws -> String {
        struct Answer: Decodable { let name: String }
        var request = request("api/pictures", quietFor: 60)
        request.httpMethod = "POST"
        request.httpBody = picture.jpeg
        let kept: Answer = try await answer(to: request)
        return kept.name
    }

    /// One picture of a message in a conversation.
    func picture(_ index: Int, of message: String, in terminal: String) async throws -> Data {
        struct Wanted: Encodable {
            let terminal: String
            let id: String
            let index: Int
        }
        let wanted = Wanted(terminal: terminal, id: message, index: index)
        let (data, response) = try await line.data(for: post("api/picture", wanted, quietFor: 30))
        try check(response, body: data)
        return data
    }

    /// Whether the Mac can send alerts to this app.
    func sendsAppAlerts() async throws -> Bool {
        struct Answer: Decodable { let app: Bool }
        let found: Answer = try await answer(to: request("api/alerts", quietFor: 10))
        return found.app
    }

    /// Asks for alerts on this phone, by the name Apple gave it.
    func allowAlerts(on device: String) async throws {
        struct Answer: Decodable {}
        let _: Answer = try await answer(to: post("api/alerts", ["device": device], quietFor: 10))
    }

    /// Has the bridge forget this phone, by the name Apple gave it.
    func endAlerts(on device: String) async throws {
        struct Answer: Decodable {}
        var request = try post("api/alerts", ["device": device], quietFor: 5)
        request.httpMethod = "DELETE"
        let _: Answer = try await answer(to: request)
    }

    private var line: BridgeLine { BridgeLine(bridge: self) }

    private func post(_ path: String, _ body: some Encodable, quietFor seconds: TimeInterval) throws -> URLRequest {
        var request = request(path, quietFor: seconds)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func answer<Answer: Decodable>(to request: URLRequest) async throws -> Answer {
        let (data, response) = try await line.data(for: request)
        try check(response, body: data)
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    private struct Refusal: Decodable {
        let message: String
    }

    private func request(_ path: String, quietFor seconds: TimeInterval) -> URLRequest {
        var request = URLRequest(url: address.appending(path: path), timeoutInterval: seconds)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    private func check(_ response: URLResponse, body: Data = Data()) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        default:
            guard let refusal = try? JSONDecoder().decode(Refusal.self, from: body) else { throw BridgeError.away }
            throw BridgeError.declined(refusal.message)
        }
    }
}
